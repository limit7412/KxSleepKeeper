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

## Setting the direction in advance

The operations above lock to the direction your body has at that moment.
If you lock after the direction has already drifted in your sleep, the drifted direction becomes the reference.
To avoid this, you can decide the direction for your legs beforehand and save it.

1. Press "Set direction" in the "Leg anchor direction" band of the dashboard tab
2. Lie down the way you usually sleep. While the page is open, an arrow for the direction being set stays at your feet
3. Press "Match my current body direction", or turn the arrow 5 degrees at a time with the counterclockwise and clockwise buttons until it runs along your body
4. Press "Save"

The saved direction is stored in `anchor.direction_deg` as an angle relative to the play space.
Set it again after moving the bed or changing the orientation of the play space.

Only automatic locking (the next section and the sleep mode link) uses the saved direction.
The long press and the buttons still lock to the direction your body has at that moment.
The saved direction is also not used while `anchor.mode` is `"freeze"`. The automatic locking in the next section does not act with `"freeze"` either.

## Locking automatically when lying down

Turning "Auto anchor" on in the band locks after you have been lying down for 10 seconds and releases 3 seconds after you sit up.
You can leave it on, so nothing has to be done each night. It is off by default.

Lying down is decided from the positions of the head and hips.
You count as lying down when the line from head to hips tilts 60 degrees or more from vertical and the two are at least 40 cm apart horizontally.
You count as up again when the tilt returns to 40 degrees or less. In between, the previous decision is kept.
Height is not used, so the decision does not change when the play space height is off.

While it is on, lying down for 10 seconds locks even if you do not intend to sleep.
If you want to move your legs while lying down to talk or watch something, turn it off or release with the long press.
After a manual release, it does not lock again automatically until you sit up and lie down again.

These angles and times are provisional values chosen without recordings from real hardware.

## Settings

| Key | Default | Meaning |
| --- | --- | --- |
| `anchor.enabled` | `true` | Whether to use the foot direction lock |
| `anchor.mode` | `"direction"` | `"direction"` restores only the direction and keeps foot motion. `"freeze"` holds the hips and feet at the pose they had when locked |
| `anchor.follow_sleep` | `true` | Lock when OyasumiVR enters sleep mode and release when it leaves. Only acts when `sleep.oyasumivr.enabled` is true |
| `anchor.auto_lie` | `false` | Lock after you stay lying down, and release when you sit up |
| `anchor.lie_seconds` | `10.0` | Seconds lying down before locking. 1 to 120 |
| `anchor.direction_deg` | none | Reference direction (degrees) for automatic locking. Written by "Set direction" in the dashboard. -180 to 180 |
| `anchor.tracking_system` | `"standable"` | Tracking system name of the trackers to act on |
| `anchor.marker_seconds` | `5.0` | How long the arrow stays. `0` disables it |
| `input.long_press.enabled` | `true` | Whether the long press toggles the lock |
| `input.long_press.button` | `"a"` | Button to hold: `"a"`, `"application_menu"`, `"grip"`, `"trigger"`, `"touchpad"`, `"system"` |
| `input.long_press.hands` | `"both"` | `"both"` requires both hands at once, `"either"` accepts any one hand, `"left"` and `"right"` use that hand |
| `input.long_press.hold_seconds` | `2.0` | How long to hold |
| `input.long_press.haptics` | `true` | Whether to report the result with haptics |

Trackers are classified as hips, chest, knees and feet from their serial number strings.
If none can be classified, the log lists the devices that were found.
