#!/bin/zsh
set -eu
src="${0:A:h}/ThirdParty/WebRTC"
out="$1"
mkdir -p "$out"
cd "$out"
clang -target arm64-apple-macosx15.0 -std=c11 -DWEBRTC_POSIX -I"$src" -O2 -fwrapv -c "$src"/webrtc/common_audio/{signal_processing,vad}/*.c
ar rcs libRelayVAD.a ./*.o
