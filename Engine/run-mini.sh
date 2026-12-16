#!/bin/zsh
set -eu
cd "${0:A:h}"
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export RELAY_NANO="$PWD/nano-bf16"
export RELAY_LFM="$PWD/lfm-mlx-4bit"
export PYTHONPATH="$PWD/lfm-runtime:$RELAY_NANO/runtime"
export HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 TOKENIZERS_PARALLELISM=false
for required in "$RELAY_LFM/model.safetensors" "$RELAY_NANO/model/model.safetensors" "$RELAY_NANO/runtime/mlx_audio" "$PWD/lfm-runtime/mlx_vlm";do
    if [[ ! -e "$required" ]];then echo "Relay 모델 또는 실행 환경을 찾지 못했어요. $required";exit 1;fi
done
if ! curl -fsS --max-time 2 http://127.0.0.1:17862/ >/dev/null 2>&1;then
    nohup "$PWD/.venv/bin/python" -B -u engine.py --role mini </dev/null >engine.log 2>&1 &!
fi
for i in {1..55}; do
    if curl -sf --max-time 2 http://127.0.0.1:17862/ |grep -q '"visionReady": true.*"asrReady": true';then
        echo 'Mac mini · LFM2.5-VL 3B · Transcribe Nano BF16 준비 완료'
        exit 0
    fi
    sleep 1
done
echo 'Mac mini의 Relay 모델 로드 상태를 확인하세요.'
exit 1
