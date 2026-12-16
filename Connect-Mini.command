#!/bin/zsh
set -eu
set -o pipefail
cd "${0:A:h}"
# The inference host, as user@address. Set RELAY_MINI or keep it in an untracked ".mini" file.
remote="${RELAY_MINI:-}"
if [[ -z "$remote" && -f .mini ]]; then remote="$(tr -d '[:space:]' < .mini)"; fi
if [[ -z "$remote" ]]; then echo 'Set RELAY_MINI=user@address, or write it to a .mini file next to this script.'; exit 1; fi
if curl --max-time 2 -fsS http://127.0.0.1:17862/ 2>/dev/null|grep -q 'mini';then
    echo 'Relay가 Mac mini에 연결되어 있습니다.'
    exit 0
fi
echo 'Mac mini의 SSH 암호가 필요할 수 있습니다.'
control="$(mktemp -d -t relaymini)/connection"
echo 'Mac mini의 Relay 엔진을 현재 버전으로 업데이트합니다.'
COPYFILE_DISABLE=1 tar -C Engine -cf - engine.py protocol.py speech.py vision.py calculator.py run-mini.sh | \
ssh -o ControlMaster=yes -o ControlPath="$control" -o ControlPersist=30m -o ServerAliveInterval=20 -o ServerAliveCountMax=3 -o ConnectTimeout=8 -o ExitOnForwardFailure=yes -L 127.0.0.1:17862:127.0.0.1:17862 "$remote" 'cd "$HOME/Library/Application Support/Relay" && tar -xf - && /bin/zsh run-mini.sh'
echo 'Relay에서 Mac mini를 선택하세요.'
