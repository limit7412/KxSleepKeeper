# Height protection

[日本語](height.md) | English

When the HMD loses tracking and recovers, SteamVR may reload the standing zero pose of the play space, and the floor height can change.
KxSleepKeeper remembers the standing zero pose just before tracking was lost and compares it with the one after recovery.
If its height or horizontal position has changed, it writes back the standing zero pose from just before the loss.

More than the height is restored.
A reload replaces the whole standing zero pose with the saved one, so the place you are lying in shifts sideways along with the floor height.
The height, the horizontal position and the rotation are therefore restored together.

If tracking was lost and recovered but the standing zero pose did not change, it does nothing.
When tracking is disturbed, the HMD position alone can jump for a moment while the standing zero pose stays put.
The jump goes away by itself, so cancelling it by moving the standing zero pose would leave a shift behind once it does.

It also does nothing when the standing zero pose changes while the HMD is tracked.
That change cannot be told apart from moving the play space with another app, so the new height is taken as the original from then on.

A height you set by dragging the play space right after tracking recovers is also left alone.
Dragging moves the standing zero pose little by little, which sets it apart from a reload that replaces the value in one step.
The log gets a line saying the change was taken as a user operation.

Losses shorter than 1 second are not judged.

By default it only records the shift and rewrites nothing.
The record is written to the current day's log in the log folder.
To restore the original height, press the "Auto restore" button in the dashboard tab to turn it on.
Setting `height.mode` to `"restore"` in the config file and choosing "Reload config" in the tray menu does the same.

The default only records because the automatic restore has been verified on real hardware only a few times.
One reload of the standing zero pose during sleep has been recorded, and the height was restored automatically that time.
Restoring the horizontal position was added in response to that record and has not been verified on real hardware yet.
In record-only use during sleep, the current detection has not mistaken a tracking loss for a height shift.

| Key | Default | Meaning |
| --- | --- | --- |
| `height.mode` | `"observe"` | `"off"` does nothing. `"observe"` only records. `"restore"` restores the height |
| `height.settle_seconds` | `5.0` | Seconds to wait after tracking recovers before comparing the standing zero pose |
| `height.min_correction_m` | `0.05` | Nothing is restored when the shifts in height and sideways are both smaller than this (in meters) |
| `height.max_correction_m` | `3.0` | Nothing is restored when the shift in height or sideways is larger than this (in meters) |

The default wait is set longer than a recorded HMD position jump that lasted about 2 seconds.
The default lower and upper limits are provisional and will be revisited once the actual shifts have been recorded.

One second after a rewrite, the standing zero pose is read again to check that it took effect.
SteamVR can report a rewrite as accepted while the standing zero pose stays the same.
If it has not changed, the rewrite is repeated, and it gives up after three writes.

Keep two things in mind when you use `"restore"`.

- Restoring the standing zero pose is saved as part of the SteamVR play space setup. The value before each rewrite is written to the log.
- A change you make while tracking is lost, and a change that lands in one step right after recovery (such as resetting the play space position), cannot be told apart from a reload and is reverted. If you move the play space with another app while you are awake, use the OyasumiVR integration below or switch back to `"observe"`.

## OyasumiVR integration

If you use [OyasumiVR](https://github.com/Raphiiko/OyasumiVR), set `sleep.oyasumivr.enabled` to `true` in the config file.
When enabled, the height is restored automatically only while the OyasumiVR sleep mode is on.
While sleep mode is off, or while OyasumiVR cannot be found, the shift is only recorded.

| Key | Default | Meaning |
| --- | --- | --- |
| `sleep.oyasumivr.enabled` | `false` | Restore the height automatically only while the OyasumiVR sleep mode is on |
| `sleep.oyasumivr.poll_interval_s` | `5` | Interval in seconds for reading the sleep mode |

OyasumiVR must run on the same PC. KxSleepKeeper only reads the sleep mode and never changes it.

## Remembering a height, and restoring by hand

You can also restore the height by hand from the tray menu.
"Remember current height" stores the current HMD height, and "Restore height now" returns to it.
If nothing has been remembered, it returns to the height just before tracking was last lost.
The manual actions work regardless of `height.mode` and the sleep mode.

The remembered height is also the target of the automatic restore.
While a height is remembered, the automatic restore returns to the height at the time it was remembered, not to the height before tracking was lost.
Only the target height changes. The decision whether to restore stays the same.
It restores only when the reference position changed while tracking was lost, and a height you moved by hand after remembering is not undone on its own.
The horizontal position and the rotation go back to their values before tracking was lost even while a height is remembered. What is remembered is a height, so a sideways move you made after remembering stays.

The manual and the automatic restore match different things.
The manual restore matches the HMD height to the remembered value, because the person pressing it can take the same posture as when it was remembered.
The automatic restore matches the height of the reference position, that is, the floor, to the value at the time it was remembered.
The head is not necessarily at the same height during sleep, and matching the HMD height would shift the floor by the difference in posture.

"Forget remembered height" clears the remembered height.
After that, the automatic restore returns to the height before tracking was lost, and the manual restore returns to the height just before tracking was last lost.
The remembered height is lost when KxSleepKeeper exits.
If SteamVR was restarted after remembering, the automatic restore does not use the remembered height and returns to the height before tracking was lost. Remember the height again to use it.

The same actions are available in the dashboard tab. The tab and the notifications shown when the height is restored are described in [Display and notifications inside the HMD](in-hmd.en.md).
