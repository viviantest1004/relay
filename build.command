#!/bin/zsh
# Builds Relay.app next to this script.
#
#   RELAY_SIGN_IDENTITY   SHA-1 of a code-signing certificate in your keychain
#                         (security find-identity -v -p codesigning). It can also
#                         live in an untracked ".signing" file. Without it the
#                         app is ad-hoc signed, and macOS asks for the screen,
#                         accessibility and microphone permissions again after
#                         every rebuild.
#   RELAY_SKIP_ENGINE=1   leave ~/Library/Application Support/Relay/Engine alone.
set -e
cd "${0:A:h}"
if pgrep -f -q "^$PWD/Relay.app/Contents/MacOS/Relay( |$)"; then
    echo "Quit Relay before rebuilding. (Relay를 종료한 뒤 다시 빌드하세요.)"
    exit 1
fi
identity="${RELAY_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -f .signing ]]; then identity="$(tr -d '[:space:]' < .signing)"; fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if [[ -n "$identity" ]]; then
    # A missing or revoked certificate stops the build here. macOS moves an app
    # signed with a revoked certificate to the Trash when it is opened.
    security find-certificate -a -Z -p | awk -v want="$identity" '
        /^SHA-1 hash:/ {keep=($3==want); next}
        keep && /-----BEGIN CERTIFICATE-----/ {on=1}
        on {print}
        /-----END CERTIFICATE-----/ {if(on){exit}}' > "$tmp/dev.pem"
    if [[ ! -s "$tmp/dev.pem" ]]; then echo "Signing certificate $identity is not in the keychain."; exit 1; fi
    security verify-cert -c "$tmp/dev.pem" -p codeSign -R ocsp -R require
else
    identity="-"
fi
app=Relay.app/Contents
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>studio.relay.desktop</string>
<key>CFBundleShortVersionString</key><string>0.12.0</string>
<key>CFBundleVersion</key><string>39</string>
<key>CFBundleName</key><string>Relay</string>
<key>CFBundleExecutable</key><string>Relay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Spoken commands are turned into text on the inference computer you chose.</string>
</dict></plist>
PLIST
if [[ -z "${RELAY_SKIP_ENGINE:-}" ]]; then
    mkdir -p "$HOME/Library/Application Support/Relay/Engine"
    cp Engine/*.py "$HOME/Library/Application Support/Relay/Engine/"
fi
./compile-vad.sh "$tmp/vad"
swiftc -parse-as-library -I ThirdParty/WebRTC -import-objc-header ThirdParty/WebRTC/webrtc/common_audio/vad/include/webrtc_vad.h "$tmp/vad/libRelayVAD.a" -target arm64-apple-macosx15.0 -default-isolation MainActor -O Relay.swift Execution.swift Languages.swift -o "$app/MacOS/Relay"
codesign --force --sign "$identity" --timestamp=none Relay.app
codesign --verify --strict Relay.app
echo "Built $PWD/Relay.app"
