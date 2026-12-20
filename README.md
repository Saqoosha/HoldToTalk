# HoldToTalk

A macOS menu bar app that decides when your voice reaches an always-listening app. It sits between your microphone and a virtual microphone, and passes your voice through only when you want it to:

- **Push to Talk**: while you hold a key
- **My Voice Only**: only your own voice, not other people in the room
- **Look to Talk**: only while you face the screen, so turning to talk to someone keeps them out
- **Cancel Echo**: removes the sound your Mac plays, so the app doesn't hear itself through the speakers

They can be combined. It was made for voice mode in Claude Desktop, which listens all the time and sometimes answers other people in the room.

Everything runs on your Mac. HoldToTalk doesn't send audio or video anywhere, and doesn't store recordings or camera frames.

## Requirements

- macOS 15 or later on Apple silicon
- [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole), used as the virtual microphone: `brew install blackhole-2ch`

## Install

1. Install BlackHole 2ch.
2. Download the zip from [Releases](https://github.com/Saqoosha/HoldToTalk/releases/latest), unzip it and move `HoldToTalk.app` to Applications.

## Set up

1. Open HoldToTalk and allow **Microphone** and **Input Monitoring** when macOS asks.
2. In the app you talk to, choose **BlackHole 2ch** as the microphone.
3. Hold Right Shift while you speak, and release it when you are done.

If the app has no microphone setting, turn on **Use as System Input** in the HoldToTalk menu.

## Modes

**Push to Talk** (on by default) passes your voice while you hold the key.

**My Voice Only** passes only the voice you registered. Choose **Register Voice…** and read the text aloud for 30 seconds, in the place and with the microphone you normally use. The recording isn't kept; only a numeric description of your voice is saved on your Mac. Your voice reaches the app about 0.1 seconds after you start, from the start of your first word. When you and someone else talk at the same time, both pass.

**Look to Talk** passes your voice while you face the screen. It turns on My Voice Only too. Turning to either side, glancing sideways or looking down at the keyboard closes it. Opening takes about 0.2 seconds and closing about 0.5. When you turn it on, look at the screen for two seconds so it learns where that is; if you move, choose **Recalibrate Gaze**. It needs **Camera** permission, and the camera light stays on while it runs.

**Cancel Echo** listens to what your Mac plays and subtracts it from the microphone. Use it with speakers, not headphones. It needs permission to record system audio, which it uses only for the subtraction. For the first few seconds after it starts, some echo still gets through.

With every mode off, your microphone always passes through.

## Menu

| Item | What it does |
|---|---|
| Push to Talk, Look to Talk, My Voice Only | The modes above |
| Register Voice… | Records your voice for My Voice Only |
| Recalibrate Gaze | Learns where the screen is for Look to Talk |
| Key | Right Shift (default), Right Option, Right Command or Either Shift |
| Microphone | The microphone to pass through |
| Cancel Echo | The mode above |
| Use as System Input | Makes BlackHole the system's default input while HoldToTalk runs, so every app that uses the default input goes through HoldToTalk. Quitting restores your microphone |
| Launch at Login | Starts HoldToTalk when you log in |

The menu bar icon shows a filled microphone while your voice is passing through, a crossed-out one while it is not, and a warning triangle when something needs attention. Open the menu to read the problem.

## Good to know

- The orange microphone indicator stays on while HoldToTalk runs. The microphone is always read, so the start of your first word isn't lost.
- Typing a capital letter with the talk key also opens the microphone for a moment.
- My Voice Only and Look to Talk were measured on one person. Different voices, rooms and lighting may need a new voice registration or gaze calibration.
- Look to Talk uses about 20% of one CPU core.

[How it works](docs/how-it-works.md) covers the audio path, each mode and troubleshooting.

## Build from source

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

1. Run `scripts/fetch-vendor.sh`. It downloads the speaker model and libraries into `Vendor/` and checks them.
2. Change `DEVELOPMENT_TEAM` in `project.yml` to your own team.
3. Run `xcodegen generate`.
4. Open `HoldToTalk.xcodeproj` and run the `HoldToTalk` scheme.

## License

[MIT](LICENSE). Bundled components and models are listed in [Third-party notices](THIRD_PARTY_NOTICES.md).
