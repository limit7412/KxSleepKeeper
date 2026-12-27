# KxSleepKeeper

[日本語](README.md) | English

KxSleepKeeper is a Windows background app that keeps your foot direction and play space height in place while you sleep in VR.

When you sleep in VR, the estimated hip and foot trackers drift as you turn over and your feet end up pointing somewhere unexpected, and the floor height can change after the HMD loses tracking and recovers.
KxSleepKeeper starts together with SteamVR and aims to correct these while you are asleep.

## Status

Development is in progress. The core of the height restoration and the foot direction lock is in place.
Neither has been verified on a real SteamVR setup yet.

- Stays in the system tray
- Starts when SteamVR starts and exits when SteamVR exits
- Records the height shift when the HMD loses tracking and recovers. With a config change, it restores the original height
- Reads the OyasumiVR sleep mode and restores the height only while sleep mode is on
- Shows a tab in the SteamVR dashboard with the status and recent records. You can remember and restore the height from there
- Keeps the direction of the Standable hip and foot trackers at the direction they had when locked (requires registering a SteamVR driver)
- Toggles the lock with a long press on the controllers and reports the result with haptics
- Shows an arrow at your feet for a few seconds when the lock is set
- Notifies you inside the HMD through XSOverlay when the height is restored and when a manual action finishes
- Reads a config file and reloads it after manual edits
- Writes daily-rotated logs
- Checks for new versions, and downloads and applies them from the tray menu

The following are planned.

- Settings in the SteamVR dashboard
- Registering the driver from the tray menu

## Requirements

- Windows 10 or later
- SteamVR

## Usage

1. Put `KxSleepKeeper.exe` anywhere and run it. An icon appears in the system tray.
2. If SteamVR is running, the first launch registers the app for SteamVR auto-launch. From then on it starts together with SteamVR.

You can register and unregister from the tray menu.
If you launch it while SteamVR is not running, it does not start SteamVR. It keeps running and registers itself once SteamVR starts.

The config, logs and the generated vrmanifest are written to `%APPDATA%\KxSleepKeeper\`.

## Height protection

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

### OyasumiVR integration

If you use [OyasumiVR](https://github.com/Raphiiko/OyasumiVR), set `sleep.oyasumivr.enabled` to `true` in the config file.
When enabled, the height is restored automatically only while the OyasumiVR sleep mode is on.
While sleep mode is off, or while OyasumiVR cannot be found, the shift is only recorded.

| Key | Default | Meaning |
| --- | --- | --- |
| `sleep.oyasumivr.enabled` | `false` | Restore the height automatically only while the OyasumiVR sleep mode is on |
| `sleep.oyasumivr.poll_interval_s` | `5` | Interval in seconds for reading the sleep mode |

OyasumiVR must run on the same PC. KxSleepKeeper only reads the sleep mode and never changes it.

You can also restore the height by hand from the tray menu.
"Remember current height" stores the current HMD height, and "Restore height now" returns to it.
If nothing has been remembered, it returns to the height just before tracking was last lost.
The manual actions work regardless of `height.mode` and the sleep mode.

### XSOverlay notifications

If [XSOverlay](https://store.steampowered.com/app/1173510/XSOverlay/) is running on the same PC, the following are shown inside the HMD.

- The result of the manual actions (remembering and restoring the height)
- That the height was restored automatically, or that a shift could not be restored

Automatic notifications are silent. When the OyasumiVR integration is enabled, automatic notifications are not shown while sleep mode is on.

| Key | Default | Description |
| --- | --- | --- |
| `xsoverlay.enabled` | `true` | Send notifications to XSOverlay |
| `xsoverlay.port` | `42070` | Port of the XSOverlay WebSocket API |

### Dashboard tab

A "KxSleepKeeper" tab appears in the SteamVR dashboard.
You can check the following without taking off the HMD.

- HMD tracking state and how many times tracking was lost
- The height protection mode and the remembered height
- The OyasumiVR sleep mode
- Recent records (how long tracking was lost, the height difference, and what was done)

The tab has "Remember current height" and "Restore height now" buttons, which do the same as the tray menu.
Settings cannot be changed from the tab. Edit the config file instead.

Set `dashboard.enabled` to `false` in the config file if you do not want the tab.

## Foot direction lock

Virtual trackers that estimate the body from the head and hands, such as Standable, can leave the feet bent away from the head after you turn over in your sleep.
KxSleepKeeper remembers the direction at the moment you lock it, and rotates the poses of the hip and foot trackers back to that direction.

Poses can only be rewritten inside the SteamVR process, so this feature uses a SteamVR driver.
Without the driver, everything else keeps working and only the lock reports "The driver is not responding".

**This feature has never been run on a real SteamVR setup.**
The driver is loaded into SteamVR itself (vrserver), so a defect can affect all of SteamVR.
Try it while you are awake, not right before sleeping.
See "Removing the driver" for how to recover if SteamVR stops starting.

### Installing the driver

1. Extract the release zip (`KxSleepKeeper-<version>.zip`) to a place you will not move later. SteamVR records the location of the extracted folder, and stops loading the driver if the folder moves.
2. Quit SteamVR.
3. Open PowerShell in the extracted folder and run:

   ```powershell
   powershell -ExecutionPolicy Bypass -File install-driver.ps1
   ```

4. Start SteamVR. The driver is registered if the log (`%APPDATA%\KxSleepKeeper\logs\`) contains "ドライバとつながった" (connected to the driver).

### Removing the driver

Quit SteamVR and run this in the same folder:

```powershell
powershell -ExecutionPolicy Bypass -File install-driver.ps1 -Uninstall
```

If you cannot use the script, open `%LOCALAPPDATA%\openvr\openvrpaths.vrpath` in a text editor and delete the line ending with `kxsleepkeeper` from the `external_drivers` array.
Turning `kxsleepkeeper` off in the SteamVR settings (Startup / Shutdown → Manage Add-ons) also stops it from loading.

### Locking and releasing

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

### Settings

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

## Updates

KxSleepKeeper checks GitHub Releases at startup and every 24 hours, and shows a balloon when a new version is available.
It never downloads on its own. The download starts when you choose "Download update" in the tray menu.
The downloaded version replaces the executable on the next start. Choose "Apply update and restart" to switch right away.

Set `update.check_enabled` to `false` in the config file to turn the check off.
Set `update.channel` to `"test"` to receive pre-releases as well. The default, `"stable"`, follows stable releases only.

The downloaded file is verified against the SHA-256 digest that GitHub records for the release asset.
To replace the executable, KxSleepKeeper temporarily creates `KxSleepKeeper.exe.new` and `KxSleepKeeper.exe.old` next to it, so updates cannot be applied in a folder that is not writable.

## Development

Build and test instructions are in the [development guide](docs/development.md) and the code layout is in the [architecture document](docs/architecture.md). Both are written in Japanese.

## License

[MIT License](LICENSE).
Licenses of the software this app depends on are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
