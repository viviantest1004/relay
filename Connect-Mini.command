#!/bin/zsh
set -eu
set -o pipefail
cd "${0:A:h}"
# The inference host, as user@address. Set RELAY_MINI or keep it in an untracked ".mini" file.
remote="${RELAY_MINI:-}"
if [[ -z "$remote" && -f .mini ]]; then remote="$(tr -d '[:space:]' < .mini)"; fi
if [[ -z "$remote" ]]; then echo 'Set RELAY_MINI=user@address, or write it to a .mini file next to this script.'; exit 1; fi
if curl --max-time 2 -fsS http://127.0.0.1:17862/ 2>/dev/null|grep -q 'mini';then
    echo 'Relay is already connected to the inference host.'
    exit 0
fi
echo 'You may be asked for the SSH password of the inference host.'
control="$(mktemp -d -t relaymini)/connection"
echo 'Copying the current engine to the inference host and starting it.'
COPYFILE_DISABLE=1 tar -C Engine -cf - engine.py protocol.py speech.py vision.py calculator.py run-mini.sh | \
ssh -o ControlMaster=yes -o ControlPath="$control" -o ControlPersist=30m -o ServerAliveInterval=20 -o ServerAliveCountMax=3 -o ConnectTimeout=8 -o ExitOnForwardFailure=yes -L 127.0.0.1:17862:127.0.0.1:17862 "$remote" 'cd "$HOME/Library/Application Support/Relay" && tar -xf - && /bin/zsh run-mini.sh'
echo 'Connected. Pick Mac mini in the host menu of Relay. Run this again if the connection drops.'
