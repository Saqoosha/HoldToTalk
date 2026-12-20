# HoldToTalk

A macOS menu bar app that turns any always-listening app into push-to-talk. Your microphone reaches the app only while you hold a key.

It was made for voice mode in Claude Desktop, which listens all the time and sometimes answers other people in the room.

## Requirements

- macOS 15 or later
- [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole), used as the virtual microphone: `brew install blackhole-2ch`
- To build: Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build

1. Run `xcodegen generate`.
2. Open `HoldToTalk.xcodeproj`.
3. Run the `HoldToTalk` scheme.

The `HoldToTalk Release` scheme signs with a Developer ID certificate. To build with your own account, change `DEVELOPMENT_TEAM` in `project.yml`.

## Set up

1. Open HoldToTalk and allow **Microphone** and **Input Monitoring** when macOS asks.
2. In the app you talk to, choose **BlackHole 2ch** as the microphone.
3. Hold Right Shift while you speak, and release it when you are done.

If the app has no microphone setting, turn on **Use as System Input** in the HoldToTalk menu.

## Menu

| Item | What it does |
|---|---|
| Key | Right Shift (default), Right Option, Right Command or Either Shift |
| Microphone | The microphone to pass through |
| Use as System Input | Makes BlackHole the system's default input while HoldToTalk runs. Every app that uses the default input then becomes push-to-talk. Quitting restores your microphone |
| Launch at Login | Starts HoldToTalk when you log in |

The menu bar icon shows a filled microphone while your voice is passing through, a crossed-out one while it is not, and a warning triangle when something needs attention. Open the menu to read the problem.

## Good to know

- The orange microphone indicator stays on while HoldToTalk runs. The microphone is always read, so the start of your first word isn't lost. While the key is up, only silence is passed on.
- HoldToTalk does not record audio, save it or send it over the network.
- Typing a capital letter with the talk key also opens the microphone for a moment.

[How it works](docs/how-it-works.md) covers the audio path, key detection and troubleshooting.
