#!/bin/zsh
set -eu
cd "${0:A:h}"
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export RELAY_NANO="$PWD/nano-bf16"
export RELAY_LFM="$PWD/lfm-mlx-4bit"
export PYTHONPATH="$PWD/lfm-runtime:$RELAY_NANO/runtime"
export HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 TOKENIZERS_PARALLELISM=false
for required in "$RELAY_LFM/model.safetensors" "$RELAY_NANO/model/model.safetensors" "$PWD/.venv/bin/python";do
    if [[ ! -e "$required" ]];then echo "Relay: missing $required. Run Engine/setup.sh host on this Mac first.";exit 1;fi
done
# The two runtimes may live in the environment or in the folders on PYTHONPATH above.
if ! "$PWD/.venv/bin/python" -c 'import importlib.util as u,sys; sys.exit(any(u.find_spec(m) is None for m in ("mlx_audio","mlx_vlm")))';then
    echo "Relay: mlx-audio or mlx-vlm is not installed. Run Engine/setup.sh host on this Mac first.";exit 1
fi
if ! curl -fsS --max-time 2 http://127.0.0.1:17862/ >/dev/null 2>&1;then
    nohup "$PWD/.venv/bin/python" -B -u engine.py --role mini </dev/null >engine.log 2>&1 &!
fi
for i in {1..55}; do
    if curl -sf --max-time 2 http://127.0.0.1:17862/ |grep -q '"visionReady": true.*"asrReady": true';then
        echo 'Relay host ready: LFM2.5-VL 3B, Transcribe 2.0 Nano BF16'
        exit 0
    fi
    sleep 1
done
echo 'Relay host: the models did not finish loading. See engine.log in this folder.'
exit 1
