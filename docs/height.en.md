# Height protection

[日本語](height.md) | English

When the HMD loses tracking and recovers, SteamVR may reload the standing zero pose of the play space, and the floor height can change.
KxSleepKeeper remembers the HMD height just before tracking was lost and compares it with the height after recovery.
Your head barely moves while you sleep, so if the height has changed, it treats the play space as what moved, not your head.

By default it only records the shift and rewrites nothing.
The record is written to the current day's log in the log folder.
To restore the original height, set `height.mode` to `"restore"` in the config file and choose "Reload config" in the tray menu.

| Key | Default | Meaning |
| --- | --- | --- |
| `height.mode` | `"observe"` | `"off"` does nothing. `"observe"` only records. `"restore"` restores the height |
| `height.settle_seconds` | `2.0` | Seconds to wait after tracking recovers before measuring the height |
| `height.min_correction_m` | `0.05` | Shifts smaller than this (in meters) are left alone |
| `height.max_correction_m` | `3.0` | Shifts larger than this (in meters) are left alone |

The numeric defaults are provisional and will be revisited once the actual shifts have been recorded.

Keep two things in mind when you use `"restore"`.

- Restoring the height is saved as part of the SteamVR play space setup. The value before each rewrite is written to the log.
- The app cannot tell whether your head moved or the play space moved. If you sit up or take the HMD off while tracking is lost, it moves the height to cancel that movement. Use the OyasumiVR integration below, or switch back to `"observe"` before you get up.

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
