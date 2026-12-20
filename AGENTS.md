# HoldToTalk

macOS menu bar app between the microphone and a virtual microphone (BlackHole 2ch). It passes the voice only when the modes allow: Push to Talk (key), My Voice Only (speaker check), Look to Talk (gaze), plus Cancel Echo. Made for Claude Desktop voice mode.

- Project file is generated: edit `project.yml`, then `xcodegen generate`. `*.xcodeproj`, `build/` and `Vendor/` are not tracked
- `scripts/fetch-vendor.sh` fills `Vendor/` (sherpa-onnx static libs and C header, CAM++ speaker model, SpeexDSP echo canceller built into `libspeexecho.a`) and checks every hash. Run it before the first build
- `Resources/Gaze.mlpackage` is tracked. It comes from `scripts/convert-gaze-model.py` (needs torch and coremltools; `torch.jit.trace` is gone in torch 2.16, the script uses `torch.export`)
- Design, measurements and why each choice was made: `docs/how-it-works.md`. Update it when behavior or numbers change
- Arm64 only: the sherpa-onnx static libraries are arm64
- Scheme `HoldToTalk Release` builds the copy for `/Applications`, signed with the personal Developer ID (VCFY2GFR89). Debug uses Apple Development, so switching between the two makes macOS ask for permissions again
- Permissions: Microphone, Input Monitoring, Camera (Look to Talk), system audio recording (Cancel Echo)
- Release: bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, build `HoldToTalk Release`, zip with `ditto -c -k --keepParent`, `xcrun notarytool submit --keychain-profile notarytool-profile --wait`, `xcrun stapler staple` the app, zip again, then `gh release create`
- Checking a build: the Xcode MCP build is right even when a plain `grep -c` on the binary looks wrong; search the binary with `strings`
- Gotchas hit while building: Core Image's `render(toBitmap:)` writes the top row first (flipping it fed the gaze model upside-down faces); macOS voice processing (`kAudioUnitSubType_VoiceProcessingIO`) also ducks other apps and lowers the mic level they get
