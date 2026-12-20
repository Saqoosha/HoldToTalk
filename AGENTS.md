# HoldToTalk

macOS menu bar app. Passes the microphone to a virtual microphone only while a key is held, so always-listening apps (Claude Desktop voice mode) become push-to-talk.

- Project file is generated: edit `project.yml`, then `xcodegen generate`. `*.xcodeproj` and `build/` are not tracked
- Scheme `HoldToTalk Release` builds the copy for `/Applications`, signed with the personal Developer ID (VCFY2GFR89). Debug uses Apple Development, so switching between the two makes macOS ask for the permissions again
- Virtual microphone is BlackHole 2ch (UID `BlackHole2ch_UID`), installed separately
- `MicGate` puts the microphone and BlackHole in one private aggregate device: one IO callback, drift corrected by Core Audio. It writes silence while closed; never stop the stream instead
- `KeyMonitor` is a listen-only event tap. Password fields hide key events from it, so it also polls the modifier state while the key is down
- Needs Microphone and Input Monitoring permission
- "Use as System Input" changes the system default input and restores it on quit, or on the next launch after a crash
- Audio path, gate timing, key detection and troubleshooting: `docs/how-it-works.md`. Update it when those change
- Release: bump `MARKETING_VERSION`, build `HoldToTalk Release`, zip with `ditto -c -k --keepParent`, `xcrun notarytool submit --keychain-profile notarytool-profile --wait`, `xcrun stapler staple` the app, zip again, then `gh release create`
