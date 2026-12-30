# Foot direction lock

[日本語](foot-anchor.md) | English

Virtual trackers that estimate the body from the head and hands, such as Standable, can leave the feet bent away from the head after you turn over in your sleep.
KxSleepKeeper remembers the direction at the moment you lock it, and rotates the poses of the hip and foot trackers back to that direction.

Poses can only be rewritten inside the SteamVR process, so this feature uses a SteamVR driver.
Without the driver, everything else keeps working and only the lock reports "The driver is not responding".

The driver is loaded into SteamVR itself (vrserver), so a defect can affect all of SteamVR.
Loading the driver and the manual lock have been verified on two setups: an HMD tracked by Lighthouse base stations, and a Steam Frame. Both ran together with Standable.
On any other setup, try it for the first time while you are awake, not right before sleeping.
See "Removing the driver" for how to recover if SteamVR stops starting.

## Installing the driver

The driver is included in the app's exe, and you can install it from the SteamVR dashboard.

1. Press "Driver" on the KxSleepKeeper tab of the dashboard.
2. Press "Install driver".
3. Restart SteamVR.

Installing writes the driver files to `%APPDATA%\KxSleepKeeper\drivers\<version>\` and registers that folder with SteamVR.
SteamVR loads drivers only when it starts, so the page shows "Restart needed" until you restart it.
After the restart, the driver is loaded if the same page shows "Running".

"Install the leg anchor driver" in the tray menu does the same thing, and is available even when SteamVR is not running.

## Updating the driver

After the app is updated, it switches the registered driver to the same version the next time the app starts.
The new driver is loaded the next time SteamVR starts after that.
Until then the previous driver keeps running, and it stays usable as long as the protocol is the same.
When a version changes the protocol, the leg anchor card shows "Restart needed"; restart SteamVR.

Only a driver installed from the dashboard or the tray menu is switched automatically.
For a driver registered from the release zip with `install-driver.ps1`, the driver page shows "Update driver".
Pressing it removes the registration of the zip's folder and registers the version included in the app.

## Removing the driver

Press "Remove" twice on the driver page, or choose "Remove the leg anchor driver" in the tray menu.
The registration is removed, and the driver is no longer loaded after SteamVR restarts.

If SteamVR stops starting, you cannot open the dashboard.
In that case, start `KxSleepKeeper.exe` from the desktop and remove the driver from the tray menu.

If the app is not usable either, open `%LOCALAPPDATA%\openvr\openvrpaths.vrpath` in a text editor and delete the line ending with `kxsleepkeeper` from the `external_drivers` array.
Turning `kxsleepkeeper` off in the SteamVR settings (Startup / Shutdown → Manage Add-ons) also stops it from loading.

### Registering by hand from the zip

The release zip also contains the driver and `install-driver.ps1`.
Extract the zip to a place you will not move later, quit SteamVR, and run this in the extracted folder:

```powershell
powershell -ExecutionPolicy Bypass -File install-driver.ps1
```

Add `-Uninstall` to remove the registration.
A driver registered this way is not switched automatically when the app is updated.

## Locking and releasing

Any of these toggles the lock.

- Hold the A button on both controllers for 2 seconds
- The "Leg anchor" button in the dashboard tab
- "Anchor leg direction" in the tray menu

You get one haptic pulse when locked, two when released, and four short ones when the lock failed.
When locked, an arrow showing the direction appears above your body for 5 seconds.

The lock only acts while you are lying down.
When the head and hips are closer than 20 cm horizontally, which means standing or sitting, the direction cannot be determined and nothing is corrected.
The correction ramps up until the distance exceeds 40 cm.

If KxSleepKeeper exits or stops responding, the driver releases the lock by itself after 10 seconds.

## Setting the direction in advance

Until a direction is saved, locking uses the direction your body has at that moment.
If you lock after the direction has already drifted in your sleep, the drifted direction becomes the reference.
To avoid this, you can decide the direction for your legs beforehand and save it.

The saved direction is the reference for every way of locking: the long press, the buttons, and automatic locking.
When the lock is applied, the hips and feet turn to the saved direction, whichever way your body is facing.
The head is not moved, so if the saved direction differs from the way you are lying, your body appears bent against your neck by that difference.
Set the direction after you are lying the way you sleep.

### Pointing with a controller

1. Press "Set direction" in the "Leg anchor" section of the dashboard tab
2. Press "Point with controller". The controllers vibrate once, briefly
3. Close the dashboard and lie down the way you usually sleep. An arrow for the direction being set floats about 40 cm above your body. Tuck your chin and look toward your feet to see it. A line of light extends from each controller to where it points
4. Hold the trigger and aim the line of light where your feet should go. While you hold it, the arrow turns to where the controller points. When you let go, the arrow stays there
5. When the arrow looks right, do the same long press as for locking (both A buttons for 2 seconds by default). This saves the direction and locks to it

Either hand's trigger works. If the long press button is set to the trigger, hold the grip instead of the trigger. The arrow does not move while the controller points nearly straight up or down.
Two minutes after the last trigger pull, the operation ends without saving and the controllers vibrate twice.
If the long press is turned off, open the dashboard again and press "Save".

### Adjusting with the buttons on the page

The buttons on the same page also move the direction, for example to fine-tune after pointing.
While this page is open, the arrow for the direction being set also stays above your body.

- "Match my current body direction" reads the current direction from head to feet. While locked it reads the corrected direction, so release the lock first
- The counterclockwise and clockwise buttons turn the arrow 5 degrees at a time
- "Save" saves the direction. Going back without saving discards the change

The saved direction is stored in `anchor.direction_deg` as an angle relative to the play space.
Set it again after moving the bed or changing the orientation of the play space.

The saved direction is not used while `anchor.mode` is `"freeze"`. The automatic locking in the next section does not act with `"freeze"` either.

## Locking automatically when lying down

Turning "Auto anchor" on in the "Leg anchor" section locks after you have been lying down for 30 seconds and releases 10 seconds after you sit up.
You can leave it on, so nothing has to be done each night. It is off by default.

Lying down is decided from the positions of the head and hips.
You count as lying down when the line from head to hips tilts 55 degrees or more from vertical and the two are at least 40 cm apart horizontally.
You count as up again when the tilt returns to 40 degrees or less. In between, the previous decision is kept.
Height is not used, so the decision does not change when the play space height is off.

While it is on, lying down for 30 seconds locks even if you do not intend to sleep.
If you want to move your legs while lying down to talk or watch something, turn it off or release with the long press.
After a manual release, it does not lock again automatically until you sit up and lie down again.

The angles and times were chosen to fit one night of recordings during sleep. The horizontal distance is a provisional value chosen without recordings.
A whole night with these values has not been verified yet.

## Settings

| Key | Default | Meaning |
| --- | --- | --- |
| `anchor.enabled` | `true` | Whether to use the foot direction lock |
| `anchor.mode` | `"direction"` | `"direction"` restores only the direction and keeps foot motion. `"freeze"` holds the hips and feet at the pose they had when locked |
| `anchor.follow_sleep` | `true` | Lock when OyasumiVR enters sleep mode and release when it leaves. Only acts when `sleep.oyasumivr.enabled` is true |
| `anchor.auto_lie` | `false` | Lock after you stay lying down, and release when you sit up |
| `anchor.lie_seconds` | `30.0` | Seconds lying down before locking. 1 to 120 |
| `anchor.direction_deg` | none | Reference direction (degrees) for locking. Written by "Set direction" in the dashboard. -180 to 180 |
| `anchor.tracking_system` | `"standable"` | Tracking system name of the trackers to act on |
| `anchor.marker_seconds` | `5.0` | How long the arrow stays. `0` disables it |
| `input.long_press.enabled` | `true` | Whether the long press toggles the lock |
| `input.long_press.button` | `"a"` | Button to hold: `"a"`, `"application_menu"`, `"grip"`, `"trigger"`, `"touchpad"`, `"system"` |
| `input.long_press.hands` | `"both"` | `"both"` requires both hands at once, `"either"` accepts any one hand, `"left"` and `"right"` use that hand |
| `input.long_press.hold_seconds` | `2.0` | How long to hold |
| `input.long_press.haptics` | `true` | Whether to report the result with haptics |

Trackers are classified as hips, chest, knees and feet from their serial number strings.
If none can be classified, the log lists the devices that were found.
