# Relay

Relay is a small macOS assistant that you talk to or type to while you keep working. It watches the main display continuously, finds the control you named by reading the screen, looks at that spot once more right before it clicks, and then reports what actually changed. It sends input to the target app directly, so your own pointer and keyboard stay where they are.

Speech recognition and screen understanding run on models you host yourself, either on the same Mac or on a second Mac on your network. Nothing is sent to a cloud service.

Website: <https://relay.cholab.kr> · Download: [latest release](https://github.com/viviantest1004/relay/releases/latest)

> Relay's interface and its voice command grammar are Korean. The examples below show the Korean phrase with an English gloss.

## What you can ask for

| Request | Example |
|---|---|
| Click something by its visible name | `새 채팅 눌러 줘` (press New chat) |
| Go to a place inside an app | `애플 뮤직 홈` then `즐겨찾는 노래 가 봐` (Apple Music Home, then Favorite Songs) |
| Open an app or bring its window forward | `크롬 열어` (open Chrome) |
| Open a site in a named browser | `크롬에서 새 탭 열어서 유튜브 열어` (new Chrome tab, open YouTube) |
| Point without clicking | `검색 버튼 어디야?` (where is the Search button?) |
| Double click, right click, hover, press and hold | `보고서 더블 클릭` |
| Drag and drop, scroll | `Lime을 Plum으로 드래그해 줘`, `아래로 세 줄 스크롤해 줘` |
| Keyboard actions | `전체 선택`, `복사해 줘`, `다음 탭` |
| Short questions and arithmetic | `1000그램은 몇 킬로그램이야?`, `12,500원의 15%` |

Press **Esc twice** quickly to stop the current task and listening. Closing the panel ends the task, the microphone and every on-screen mark.

## How it works

### The screen is read all the time, not on request

Relay keeps one ScreenCaptureKit stream of the main display open while it runs. The stream is only used to notice *where* something changed. The display is divided into overlapping tiles; when a tile changes and settles, that tile alone is captured again at native resolution and read with Apple's Vision text recognizer. The result is an index of every visible line of text and its position that is already current when a request arrives.

A request waits only for the tiles it needs that are still moving. A video or a streaming chat in one corner does not hold up a click in a sidebar somewhere else.

### It looks again before it clicks

The index proposes a target. Before any input is sent, Relay takes one more native-resolution capture of just that spot and reads it again. The same words have to be at the same place. If they are not, nothing is clicked, that part of the index is thrown away, and the target is searched again from a new capture.

A line of text is only a candidate when it looks like a control: it sits in a navigation column or toolbar, has a filled button shape or a chevron, or the system reports a pressable element under it. Text inside a message, a quote, a placeholder or a screenshot is not a button, even if it says the same thing. The window under the point must be the frontmost window at that point, so covered windows are never clicked through.

### It reports what happened, not what it sent

Sending a click and seeing a result are separate steps. After the input, Relay checks, in this order:

1. the state of the element at that point (selected, checked, expanded, focused),
2. a new menu or window that belongs to the clicked app,
3. the frontmost app, for Dock items,
4. a change on screen around the target that is still there after the press animation.

The first three are reported as confirmed. The fourth is reported as "screen changed" and is not counted as proof. If none of them is seen, the result is "not confirmed". A missed row selection in a sidebar may be retried once through the accessibility API after the row is read again; buttons that could do something twice (send, new chat, purchase, delete) are never pressed a second time.

### Voice

Audio is cut into utterances on this Mac with the WebRTC voice activity detector. Sound that the Mac itself is playing is compared with the microphone and dropped before recognition. Each utterance is transcribed on the inference host, then classified: a clear instruction runs, conversation with other people, quoted commands and lines from a video are ignored. Utterances are handled in the order they were spoken; a new clear instruction replaces the task in progress.

### Where things run

| Part | Runs on |
|---|---|
| Screen capture, text recognition, target selection, input, result checks | this Mac |
| Voice activity detection, playback filter | this Mac |
| Speech to text | inference host (Cohere Transcribe 2.0 Nano, MLX, BF16) |
| Screen questions and targets that have no text | inference host (LFM2.5-VL 3B, MLX 4-bit) or Ollama on this Mac (`qwen3.5:2b-q4_K_M`) |

The inference host is reached through an SSH tunnel on `127.0.0.1:17862`. The local engine listens on `127.0.0.1:17863`.

## Requirements

- Apple silicon Mac, macOS 15.2 or later
- Xcode command line tools (Swift 6) to build
- Screen Recording, Accessibility and Microphone permission for Relay
- For speech and screen questions: the inference engine described below

## Install

### Download

Get `Relay.zip` from the [latest release](https://github.com/viviantest1004/relay/releases/latest) and unzip it. The release build is ad-hoc signed and not notarized, so macOS blocks it on first launch. Either allow it in **System Settings → Privacy & Security → Open Anyway**, or clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine Relay.app
```

Clicking by name works as soon as the three permissions are granted. Speech, questions and icon-only targets need the engine.

### Build from source

```bash
git clone https://github.com/viviantest1004/relay.git
cd relay
./build.command
open Relay.app
```

`build.command` signs ad hoc by default. With an ad-hoc signature macOS asks for the permissions again after each rebuild. To keep them, sign with a certificate from your keychain:

```bash
security find-identity -v -p codesigning
echo "<SHA-1 of the certificate>" > .signing
./build.command
```

The script checks that the certificate is present and not revoked before it builds.

### Inference engine

The engine is the Python code in `Engine/`. It is not packaged yet; it expects this layout under `~/Library/Application Support/Relay/` on the machine that runs the models:

| Path | Contents |
|---|---|
| `Engine/` | the files from this repository's `Engine/` (copied by `build.command`) |
| `venv/` (this Mac) or `.venv/` (inference host) | Python environment with `mlx`, `mlx-vlm`, `mlx-audio`, `numpy`, `scipy`, `Pillow` |
| `nano-bf16/` | [Cohere Transcribe 2.0 Nano, BF16](https://huggingface.co/mlx-community/cohere-transcribe-2.0-nano-bf16) |
| `lfm-mlx-4bit/` | [LFM2.5-VL 3B, MLX 4-bit](https://huggingface.co/LiquidAI/LFM2.5-VL-3B-MLX-4bit) (inference host) |

For a second Mac, put its address in a `.mini` file (`user@address`) and run `Connect-Mini.command`. It copies the engine, starts it and opens the tunnel. Then pick **Mac mini** in Relay's host menu. For a single Mac, install [Ollama](https://ollama.com), pull `qwen3.5:2b-q4_K_M`, and pick **이 Mac** (this Mac).

## Privacy

- Screen frames stay in memory on this Mac. A frame is sent to the inference host only for a question about the screen or a target that cannot be found by its text.
- Audio is sent to the inference host one utterance at a time and is not written to disk. Transcripts are not logged.
- The playback filter keeps about seven seconds of loudness values in memory and nothing else.
- `~/Library/Application Support/Relay/permissions.json` holds counters and the state of the last task for diagnosis. It contains no screen content, audio or text.
- Passwords are never typed. On a screen that needs your own authentication Relay stops and asks you to continue.

## Tests

```bash
python3 -B Tests/SingleAction.py
python3 -B Tests/ConversationChecks.py
python3 -B Tests/ScreenChecks.py
python3 -B Tests/EngineChecks.py
python3 -B Tests/PlaybackChecks.py
# these two need a running inference host
python3 -B Tests/ConcurrencyChecks.py --mini
python3 -B Tests/VoiceChecks.py --host mini
./Relay.app/Contents/MacOS/Relay --test
```

The suites compile parts of the Swift source into small harnesses. They cover command parsing, conversation and quote rejection, playback rejection, target selection on synthetic screens, the engine protocol and the task controller. They do not send input to your desktop.

## Status

Version 0.11.0, build 38. Measured on an M2 MacBook (2940×1912 display) with an M4 Mac mini as inference host:

| Measurement | Result |
|---|---|
| First full read of the display after launch | about 2 s (20 tiles) |
| Re-reading one changed tile | 50–110 ms |
| The confirming look before a click | about 120 ms |
| Apple Music, Home ↔ Favorite Songs, five commands in a row | 0.5–1.6 s per command, every selection confirmed; the previous build needed about 4 s for the first one |
| Dock: System Settings | 0.26 s, app confirmed in front |
| Regression suites | 7 of 7 pass |

Known limits:

- Only the main display is watched.
- Targets are found by visible text first. Icon-only controls go through the vision model, which is slower and less exact.
- Some apps ignore input that does not come from the real pointer, or come to the front when they receive it.
- Speech recognition accuracy on a real microphone in a noisy room has not been measured. The voice tests use synthetic speech.
- There is no speaker identification. Another voice saying a clear command can trigger it.
- The numbers above come from one machine and a handful of apps. They are not an accuracy rate.

## Repository layout

| Path | What it is |
|---|---|
| `Relay.swift` | panel UI, screen stream, text reading and target scoring, request parsing, input, voice front end |
| `Execution.swift` | one request from start to finish: routing, the continuous screen index, the look before a click, result checks |
| `Engine/` | inference server: speech, vision, calculator, action protocol |
| `Tests/` | regression suites and synthetic screens |
| `ThirdParty/WebRTC/` | the C voice activity detector from WebRTC, with its license |
| `site/` | the page served at relay.cholab.kr |

## Third-party code

`ThirdParty/WebRTC` contains the signal processing and voice activity detector sources from WebRTC under their original BSD-style license. See `ThirdParty/WebRTC/LICENSE` and `NOTICE.md`.
