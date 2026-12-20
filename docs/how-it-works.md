# How it works

```
microphone → HoldToTalk → BlackHole 2ch → Claude Desktop
```

What passes is decided in three steps. The talk key and the gaze decide whether talking is allowed. The voice check decides whether it is you. The gate fades the result in and out.

## Audio path

[`MicGate`](../Sources/HoldToTalk/MicGate.swift) puts the microphone and BlackHole in one private Core Audio aggregate device.

- **One clock.** The devices run on separate clocks and would slowly drift apart. The microphone is the main device, and Core Audio corrects the drift on the others.
- **One callback.** Input and output arrive together, so no extra buffering is needed between them.
- **First channel only.** The microphone's first channel is copied to both BlackHole channels.

The callback always writes, and writes silence while closed. The listening app needs to hear silence to notice that you stopped talking, so the stream is never stopped.

## Gate timing

[`Gate`](../Sources/HoldToTalk/Gate.swift) computes the gain for each sample.

| Step | Time | Why |
|---|---|---|
| Fade in | 5 ms | Avoids a click |
| Stay open after closing is asked | 200 ms | Keeps the end of the last word |
| Fade out | 20 ms | Avoids a click |

## Push to Talk

[`KeyMonitor`](../Sources/HoldToTalk/KeyMonitor.swift) uses a listen-only event tap for modifier changes. It works in every app, never blocks or changes a key, and needs Input Monitoring permission.

Password fields hide key events from event taps, so a release could be missed and leave the microphone open. While the key is down, the app also checks the modifier state every 100 ms and closes if the modifier is no longer held. Key events created by software don't update that state, so a simulated key press closes after about 100 ms.

## My Voice Only

[`VoiceFilter`](../Sources/HoldToTalk/VoiceFilter.swift) and [`SpeakerModel`](../Sources/HoldToTalk/SpeakerModel.swift).

- **Model.** The CAM++ speaker model from 3D-Speaker, run by sherpa-onnx, turns a stretch of speech into 192 numbers that are similar for the same speaker.
- **Registration.** 30 seconds are cut into 1.5-second stretches. Stretches unlike the rest, such as pauses and noises, are dropped, and the rest are averaged. Registration fails if the recording is too quiet or the voice isn't consistent.
- **Checking.** Ten times a second, the last second of audio is compared with the registered voice. Stretches below a level threshold are skipped, because comparing costs far more than measuring. A match is a similarity above 0.30. On the one voice measured, own speech scored 0.41 or more at a desk and twelve other voices 0.18 or less.
- **No fixed delay.** All audio goes into a ring buffer. On a match, playback starts where that speech began, up to a second back, so the first word isn't cut. It then skips one pitch period at a time, which sounds like slightly faster speech, until it has caught up with the microphone.

Measured on recordings: speech reached the output about 0.1 seconds after it started (0.22 at most), and when speaking stopped the output was about 0.03 seconds behind.

When the talk key or the gaze stops allowing talking, speech from before that moment still plays to its end. Nothing after it plays.

## Look to Talk

[`GazeMonitor`](../Sources/HoldToTalk/GazeMonitor.swift) and [`GazeModel`](../Sources/HoldToTalk/GazeModel.swift). The camera is asked for ten frames a second.

- **Vision** finds the face and its left-right angle, and where the pupils sit in the eyes. These catch turning away and glancing sideways.
- **Gaze model** gives the up-down angle of the gaze, which catches looking down at the keyboard. It is MobileOne S0 trained on Gaze360 from [gaze-estimation](https://github.com/yakhyo/gaze-estimation), converted to Core ML by [`scripts/convert-gaze-model.py`](../scripts/convert-gaze-model.py) with the normalization and angle decoding inside. It runs on the Neural Engine and costs the CPU about 2 ms a frame. The same model through ONNX Runtime on the CPU cost about 34 ms.
- **Calibration.** The first 20 frames after turning it on, or after **Recalibrate Gaze**, are taken as looking at the screen. Their medians are stored.
- **Rule.** Facing the screen means: left-right within 6° of the calibration, pupils within 0.1 of their calibrated place, and looking down by less than 10°. Two frames facing open; five frames away close.

On one person, with this rule, looking at the screen and the camera stayed open; the keyboard, both sides and sideways glances stayed closed; looking away while thinking was open about half the time. The up-down angle from Vision's head pose alone could not tell the keyboard from the screen.

## Cancel Echo

[`EchoCanceller`](../Sources/HoldToTalk/EchoCanceller.swift). A Core Audio process tap gives what every other app plays, mixed to mono. It joins the aggregate device as another input, on the same clock as the microphone. The SpeexDSP echo canceller subtracts it with a 170 ms filter.

The microphone is held back 10 ms first. The played sound has to arrive before its echo: on a recording, 5 ms late left 9 dB more echo, while up to 100 ms early made no difference.

macOS's own voice processing was tried first. It removed the echo too, but it also lowered other apps' sound and the microphone level they got, so it was replaced.

## System input

**Use as System Input** stores a flag while it is in effect. If the app crashes while BlackHole is the default input, the next launch restores the microphone.

## Troubleshooting

| Symptom | What to do |
|---|---|
| Warning icon, "BlackHole 2ch is not installed" | Install BlackHole 2ch |
| Warning icon, "The selected microphone is not connected" | Reconnect it, or choose another one in the menu |
| The key does nothing | Allow HoldToTalk under System Settings › Privacy & Security › Input Monitoring |
| The icon changes but the other app hears nothing | Choose BlackHole 2ch as the microphone in that app |
| The other app hears you without the key | It is using your real microphone. Choose BlackHole 2ch there |
| My Voice Only cuts your words | Register your voice again, in the place and with the microphone you use. If Cancel Echo is on, keep it on while registering |
| Look to Talk stays closed while you look at the screen | Look at the screen and choose **Recalibrate Gaze** |
| Permissions are on but ignored after switching between Debug and Release builds | The two are signed differently. Run `tccutil reset ListenEvent sh.saqoo.HoldToTalk`, `tccutil reset Microphone sh.saqoo.HoldToTalk` and `tccutil reset Camera sh.saqoo.HoldToTalk`, then reopen the app |

To watch the gate open and close:

```sh
log stream --level info --predicate 'subsystem == "sh.saqoo.HoldToTalk"'
```
