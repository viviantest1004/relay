#!/bin/zsh
# Prepares the folder the Relay engine runs from. Run it on the Mac that will run the models.
#
#   Engine/setup.sh local   this Mac runs the models: speech model + qwen3.5 2B through Ollama
#   Engine/setup.sh host    a second Apple silicon Mac runs them: speech model + LFM2.5-VL 3B
#
# Everything goes under ~/Library/Application Support/Relay (override with RELAY_HOME).
# Nothing is started here. Relay starts the local engine itself; Connect-Mini.command starts the host one.
set -eu
role="${1:-}"
if [[ "$role" == mini ]]; then role=host; fi
if [[ "$role" != local && "$role" != host ]]; then
    echo "usage: ${0:t} local|host"; exit 2
fi
if [[ "$(uname -m)" != arm64 ]]; then echo "The models run with MLX, which needs Apple silicon."; exit 1; fi

base="${RELAY_HOME:-$HOME/Library/Application Support/Relay}"
python="${RELAY_PYTHON:-python3}"
mkdir -p "$base"
if ! "$python" -c 'import sys; raise SystemExit(sys.version_info < (3, 10))'; then
    echo "Python 3.10 or later is required. Set RELAY_PYTHON to one."; exit 1
fi

venv="$base/venv"
if [[ "$role" == host ]]; then venv="$base/.venv"; fi
if [[ ! -x "$venv/bin/python" ]]; then "$python" -m venv "$venv"; fi
pip=("$venv/bin/python" -m pip install --upgrade --disable-pip-version-check)
"${pip[@]}" pip
"${pip[@]}" mlx numpy scipy pillow huggingface_hub
# Cohere Transcribe 2 support is in mlx-audio's repository but not yet in a PyPI release.
"${pip[@]}" "mlx-audio @ git+https://github.com/Blaizzy/mlx-audio.git"

fetch() {  # repository, folder, expected size of model.safetensors
    if [[ -f "$2/model.safetensors" && "$(stat -f %z "$2/model.safetensors")" == "$3" ]]; then
        echo "already present: $2"; return
    fi
    mkdir -p "$2"
    "$venv/bin/python" -c 'import sys; from huggingface_hub import snapshot_download; snapshot_download(sys.argv[1], local_dir=sys.argv[2])' "$1" "$2"
}

# Speech to text, on either role: Cohere Transcribe 2.0 Nano, BF16, 0.94 GB.
fetch mlx-community/cohere-transcribe-2.0-nano-bf16 "$base/nano-bf16/model" 938978199

if [[ "$role" == host ]]; then
    # Screen model, resident in the engine process: LFM2.5-VL 3B, MLX 4-bit, 2.4 GB.
    "${pip[@]}" mlx-vlm
    fetch LiquidAI/LFM2.5-VL-3B-MLX-4bit "$base/lfm-mlx-4bit" 2370251601
    echo
    echo "Host is ready. On the Mac that runs Relay:"
    echo "  echo \"$(id -un)@<this Mac's address>\" > .mini    # next to Connect-Mini.command"
    echo "  ./Connect-Mini.command"
else
    # Screen model, served by Ollama on 127.0.0.1:11434: qwen3.5 2B, 1.9 GB.
    here="${0:A:h}"
    if [[ -f "$here/engine.py" ]]; then
        mkdir -p "$base/Engine"
        cp "$here"/*.py "$base/Engine/"
    fi
    if command -v ollama >/dev/null 2>&1; then
        ollama pull qwen3.5:2b-q4_K_M
    else
        echo "Ollama is not installed. Install it from https://ollama.com, then run: ollama pull qwen3.5:2b-q4_K_M"
    fi
    echo
    echo "This Mac is ready. Open Relay and pick this Mac in the host menu."
fi
