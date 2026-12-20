# HoldToTalk

macOS menu bar app between the microphone and a virtual microphone (BlackHole 2ch). It passes the voice only when the modes allow: Push to Talk (key), My Voice Only (speaker check), Look to Talk (gaze), plus Cancel Echo. Made for Claude Desktop voice mode. Public repo `Saqoosha/HoldToTalk`, MIT, releases on GitHub.

Design, measurements and why each choice was made: `docs/how-it-works.md`. Update it when behavior or numbers change.

## Build and release

- Project file is generated: edit `project.yml`, then `xcodegen generate`. `*.xcodeproj`, `build/` and `Vendor/` are not tracked
- `scripts/fetch-vendor.sh` fills `Vendor/` (sherpa-onnx static libs and C header, CAM++ speaker model, SpeexDSP echo canceller built into `libspeexecho.a`) and checks every hash. Run it before the first build. Verified from a clean copy
- `Resources/Gaze.mlpackage` is tracked. It comes from `scripts/convert-gaze-model.py` (needs torch and coremltools; `torch.jit.trace` is gone in torch 2.16, the script uses `torch.export`; the repo's `models/__init__.py` imports torchvision, so the script loads `mobileone.py` alone)
- Arm64 only: the sherpa-onnx static libraries are arm64
- Scheme `HoldToTalk Release` builds the copy for `/Applications`, signed with the personal Developer ID (VCFY2GFR89). Debug uses Apple Development, so switching between the two makes macOS ask for permissions again
- Permissions: Microphone, Input Monitoring, Camera (Look to Talk), system audio recording (Cancel Echo)
- Release: bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, build `HoldToTalk Release`, zip with `ditto -c -k --keepParent`, `xcrun notarytool submit --keychain-profile notarytool-profile --wait`, `xcrun stapler staple` the app, zip again, `gh release create`, then download the public asset and run `spctl -a -vv` on it
- Settings live in `defaults read sh.saqoo.HoldToTalk` (`pushToTalk`, `myVoiceOnly`, `lookToTalk`, `cancelsEcho`, `voice`, `gazeCenter`, …)

## Testing without a person

- Virtual mic level: `ffmpeg -f avfoundation -i ":BlackHole 2ch" -t 2 -af volumedetect -f null -` (silence reads -91 dB)
- Talk key: post `flagsChanged` CGEvents for key code 60 with flags `0x20004`. `KeyMonitor` closes such a press after about 100 ms (see docs), so repeat the event every 50 ms to hold it
- Menu switches can't be clicked by automation (`AXExtrasMenuBar` returns -25212 for this `MenuBarExtra`). Change the setting with `defaults write sh.saqoo.HoldToTalk <key> -bool …` and relaunch
- Voice and gaze checks were tuned by running the real Swift classes on recordings, not by listening. Recording method that worked: a guided script showing text to read, 30 s enrollment + 30 s test + 20 s at 2 m; other voices from LibriSpeech `dev-clean-2` played through the speaker and recorded with the same mic. Gaze: 8 s each looking at screen, camera, keyboard, both sides, eyes-only glance, thinking, then screen again after re-sitting; store angles only

## Gotchas hit

- **Gaze model fed upside-down faces.** Symptom: pitch stayed at -20…-43° whatever was looked at. Cause: Core Image's `render(toBitmap:)` already writes the top row first, and the code flipped it again. Now `GazeModel` lets Vision crop through `VNCoreMLRequest.regionOfInterest`
- **macOS voice processing degrades audio.** `kAudioUnitSubType_VoiceProcessingIO` cancelled echo but ducked other apps (Claude's voice got quieter) and cut the mic level other apps get by about 25 dB. Replaced by SpeexDSP + process tap. Its `AVAudioEngine` path failed with -10875 on `AudioUnitInitialize` without an output node
- **Echo canceller needs the played sound first.** Played sound arriving 5 ms after its echo left 9 dB more echo; `EchoCanceller` holds the mic back 10 ms
- **Recording during a Claude voice call is about 27 dB quieter.** (cause unconfirmed; likely the call's own processing) A voice registered or measured during a call scores worse, so register with the call ended
- **Speech detection in quiet recordings.** "Within 30 dB of the loudest frames" counted pauses as speech in quiet recordings and dragged scores down. Use noise floor + 35–40% of the range (`VoiceFilter.speechStart`)
- **Gaze CPU.** The gaze model on ONNX Runtime CPU cost about 34 ms of CPU a frame whatever the thread count; Core ML on the Neural Engine costs about 2 ms. The camera delivering 30 fps while 10 were used cost CPU in the camera driver, so `GazeMonitor` sets 10 fps on the device
- **Xcode MCP build raced an edit.** A `BuildProject` sent in the same batch as a file edit built the old file. Build after edits finish, and check new strings with `strings <binary>` (a plain `grep -c` on the binary looked wrong once)

## Baselines (MacBook Pro, one person)

- CPU: Push to Talk only about 2.5%; My Voice Only adds about 5–8% while allowed; Look to Talk about 19% total
- Speaker check (CAM++, 1 s windows): own voice 0.41+ at a desk, 12 other voices ≤ 0.18; threshold 0.30. Speech reached the output about 0.1 s after it started
- Gaze rule (yaw ±6°, pupil ±0.1, down < 10°, open 2 frames, close 5): screen/camera open 100%, keyboard/sides/glance 0%, thinking 45%
- Echo: speaker sound in the mic about -32 dB, after cancelling about -48 dB within 10 s (room noise about -50 dB)
- App 63 MB, release zip 38 MB

## Open

- Look to Talk at 5 fps instead of 10 would roughly halve its CPU, at about 0.4 s to open and 0.6 s to close (not tried)
- The **Register Voice…** window has never been used; the voice was registered from a file. Registering with Cancel Echo on is untested
- **Launch at Login** and the restore of the default input after **Use as System Input** are untested
- Voice and gaze thresholds come from one person in one room
