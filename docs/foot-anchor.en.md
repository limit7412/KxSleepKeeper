# Foot direction lock

[日本語](foot-anchor.md) | English

Virtual trackers that estimate the body from the head and hands, such as Standable, can leave the feet bent away from the head after you turn over in your sleep.
KxSleepKeeper remembers the direction at the moment you lock it, and rotates the poses of the hip and foot trackers back to that direction.

Poses can only be rewritten inside the SteamVR process, so this feature uses a SteamVR driver.
Without the driver, everything else keeps working and only the lock reports "The driver is not responding".

**This feature has never been run on a real SteamVR setup.**
The driver is loaded into SteamVR itself (vrserver), so a defect can affect all of SteamVR.
Try it while you are awake, not right before sleeping.
See "Removing the driver" for how to recover if SteamVR stops starting.

## Installing the driver

1. Extract the release zip (`KxSleepKeeper-<version>.zip`) to a place you will not move later. SteamVR records the location of the extracted folder, and stops loading the driver if the folder moves.
2. Quit SteamVR.
3. Open PowerShell in the extracted folder and run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File install-driver.ps1
   ```

4. Start SteamVR. The driver is registered if the log (`%APPDATA%\KxSleepKeeper\logs\`) contains "ドライバとつながった" (connected to the driver).

## Removing the driver

Quit SteamVR and run this in the same folder:

```powershell
powershell -ExecutionPolicy Bypass -File install-driver.ps1 -Uninstall
```

If you cannot use the script, open `%LOCALAPPDATA%\openvr\openvrpaths.vrpath` in a text editor and delete the line ending with `kxsleepkeeper` from the `external_drivers` array.
Turning `kxsleepkeeper` off in the SteamVR settings (Startup / Shutdown → Manage Add-ons) also stops it from loading.

## Locking and releasing

Any of these toggles the lock.

- Hold the A button on both controllers for 2 seconds
- The "Leg anchor" button in the dashboard tab
- "Anchor leg direction" in the tray menu

You get one haptic pulse when locked, two when released, and four short ones when the lock failed.
When locked, an arrow showing the direction appears at your feet for 5 seconds.

The lock only acts while you are lying down.
When the head and hips are closer than 20 cm horizontally, which means standing or sitting, the direction cannot be determined and nothing is corrected.
The correction ramps up until the distance exceeds 40 cm.

If KxSleepKeeper exits or stops responding, the driver releases the lock by itself after 10 seconds.

## Settings

| Key | Default | Meaning |
| --- | --- | --- |
| `anchor.enabled` | `true` | Whether to use the foot direction lock |
| `anchor.mode` | `"direction"` | `"direction"` restores only the direction and keeps foot motion. `"freeze"` holds the hips and feet at the pose they had when locked |
| `anchor.follow_sleep` | `true` | Lock when OyasumiVR enters sleep mode and release when it leaves. Only acts when `sleep.oyasumivr.enabled` is true |
| `anchor.tracking_system` | `"standable"` | Tracking system name of the trackers to act on |
| `anchor.marker_seconds` | `5.0` | How long the arrow stays. `0` disables it |
| `input.long_press.enabled` | `true` | Whether the long press toggles the lock |
| `input.long_press.button` | `"a"` | Button to hold: `"a"`, `"application_menu"`, `"grip"`, `"trigger"`, `"touchpad"`, `"system"` |
| `input.long_press.hands` | `"both"` | `"both"` requires both hands at once, `"either"` accepts any one hand, `"left"` and `"right"` use that hand |
| `input.long_press.hold_seconds` | `2.0` | How long to hold |
| `input.long_press.haptics` | `true` | Whether to report the result with haptics |

Trackers are classified as hips, chest, knees and feet from their serial number strings.
If none can be classified, the log lists the devices that were found.
