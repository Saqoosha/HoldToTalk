# HoldToTalk

A macOS menu bar app that turns any always-listening app into push-to-talk. Your microphone reaches the app only while you hold a key.

It was made for voice mode in Claude Desktop, which listens all the time and sometimes answers other people in the room.

## Requirements

- macOS 15 or later. The download is for Apple silicon; on an Intel Mac, build from source
- [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole), used as the virtual microphone: `brew install blackhole-2ch`

## Install

1. Install BlackHole 2ch.
2. Download the zip from [Releases](https://github.com/Saqoosha/HoldToTalk/releases/latest), unzip it and move `HoldToTalk.app` to Applications.

## Set up

1. Open HoldToTalk and allow **Microphone** and **Input Monitoring** when macOS asks.
2. In the app you talk to, choose **BlackHole 2ch** as the microphone.
3. Hold Right Shift while you speak, and release it when you are done.

If the app has no microphone setting, turn on **Use as System Input** in the HoldToTalk menu.

## Menu

| Item | What it does |
|---|---|
| Push to Talk | On by default. Turn it off and your voice always passes through, like a normal microphone, so you don't have to change the microphone in the other app |
| Key | Right Shift (default), Right Option, Right Command or Either Shift |
| Microphone | The microphone to pass through |
| Use as System Input | Makes BlackHole the system's default input while HoldToTalk runs. Every app that uses the default input then becomes push-to-talk. Quitting restores your microphone |
| Launch at Login | Starts HoldToTalk when you log in |

The menu bar icon shows a filled microphone while your voice is passing through, a crossed-out one while it is not, and a warning triangle when something needs attention. Open the menu to read the problem.

## Good to know

- The orange microphone indicator stays on while HoldToTalk runs. The microphone is always read, so the start of your first word isn't lost. While the key is up, only silence is passed on, unless Push to Talk is off.
- HoldToTalk does not record audio, save it or send it over the network.
- Typing a capital letter with the talk key also opens the microphone for a moment.

[How it works](docs/how-it-works.md) covers the audio path, key detection and troubleshooting.

## Build from source

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

1. Change `DEVELOPMENT_TEAM` in `project.yml` to your own team.
2. Run `xcodegen generate`.
3. Open `HoldToTalk.xcodeproj` and run the `HoldToTalk` scheme.

## License

[MIT](LICENSE)
