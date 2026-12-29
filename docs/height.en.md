# Height protection

[日本語](height.md) | English

When the HMD loses tracking and recovers, SteamVR may reload the standing zero pose of the play space, and the floor height can change.
KxSleepKeeper remembers the standing zero pose just before tracking was lost and compares it with the one after recovery.
If its height has changed, it moves the height back by that amount.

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
To restore the original height, set `height.mode` to `"restore"` in the config file and choose "Reload config" in the tray menu.

| Key | Default | Meaning |
| --- | --- | --- |
| `height.mode` | `"observe"` | `"off"` does nothing. `"observe"` only records. `"restore"` restores the height |
| `height.settle_seconds` | `5.0` | Seconds to wait after tracking recovers before comparing the standing zero pose |
| `height.min_correction_m` | `0.05` | Shifts smaller than this (in meters) are left alone |
| `height.max_correction_m` | `3.0` | Shifts larger than this (in meters) are left alone |

The default wait is set longer than a recorded HMD position jump that lasted about 2 seconds.
The default lower and upper limits are provisional and will be revisited once the actual shifts have been recorded.

Keep two things in mind when you use `"restore"`.

- Restoring the height is saved as part of the SteamVR play space setup. The value before each rewrite is written to the log.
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

## Remembering and restoring by hand

You can also restore the height by hand from the tray menu.
"Remember current height" stores the current HMD height, and "Restore height now" returns to it.
If nothing has been remembered, it returns to the height just before tracking was last lost.
The manual actions work regardless of `height.mode` and the sleep mode.

The same actions are available in the dashboard tab. The tab and the notifications shown when the height is restored are described in [Display and notifications inside the HMD](in-hmd.en.md).
