# How it works

```
microphone → HoldToTalk (gate) → BlackHole 2ch → Claude Desktop
```

## Audio path

[`MicGate`](../Sources/HoldToTalk/MicGate.swift) puts the microphone and BlackHole in one private Core Audio aggregate device.

- **One clock.** The two devices run on separate clocks and would slowly drift apart. The microphone is the main device, and Core Audio corrects the drift on BlackHole.
- **One callback.** Input and output arrive together, so no ring buffer is needed between them.
- **First channel only.** The microphone's first channel is copied to both BlackHole channels.

The callback always writes, and writes silence while the gate is closed. The listening app needs to hear silence to notice that you stopped talking, so the stream is never stopped.

## Gate timing

[`Gate`](../Sources/HoldToTalk/Gate.swift) computes the gain for each sample.

| Step | Time | Why |
|---|---|---|
| Fade in after press | 5 ms | Avoids a click |
| Stay open after release | 200 ms | Keeps the end of the last word |
| Fade out | 20 ms | Avoids a click |

To change these, edit the defaults in `Gate.init`.

## Key detection

[`KeyMonitor`](../Sources/HoldToTalk/KeyMonitor.swift) uses a listen-only event tap for modifier changes. It works in every app, never blocks or changes a key, and needs Input Monitoring permission.

Password fields hide key events from event taps, so a release could be missed and leave the microphone open. While the key is down, the app also checks the modifier state every 100 ms and closes the gate if the modifier is no longer held.

Key events created by software don't update that state. A simulated key press therefore closes after about 100 ms, which matters when testing.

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
| Permissions are on but ignored after switching between Debug and Release builds | The two are signed differently. Run `tccutil reset ListenEvent sh.saqoo.HoldToTalk` and `tccutil reset Microphone sh.saqoo.HoldToTalk`, then reopen the app |

To watch the gate open and close:

```sh
log stream --level info --predicate 'subsystem == "sh.saqoo.HoldToTalk"'
```
