<img src="docs/images/logo.svg" alt="KxSleepKeeper logo" width="96" height="96">

# KxSleepKeeper

[日本語](README.md) | English

KxSleepKeeper is a Windows background app that keeps your foot direction and play space height in place while you sleep in VR.

When you sleep in VR, the estimated hip and foot trackers drift as you turn over and your feet end up pointing somewhere unexpected, and the floor height can change after the HMD loses tracking and recovers.
KxSleepKeeper starts together with SteamVR and corrects these while you are asleep.

## Status

All the planned features are in, and prereleases are being verified on real SteamVR setups one by one.
Two setups have been used: an HMD tracked by Lighthouse base stations, and a Steam Frame. Both ran together with Standable.

The following have been verified on real hardware.

- Starting when SteamVR starts and exiting when SteamVR exits
- Updating to a new version
- Installing the driver and having SteamVR load it
- The manual foot lock. It picks the Standable hip, chest, knee and foot trackers and rotates them to the saved direction. On the Lighthouse setup the lock held for a whole night (about 7 hours)
- Tracking losses during sleep are not mistaken for a height shift (in record-only mode)
- Restoring the height automatically when SteamVR reloaded the standing zero pose during sleep and the height changed (once, on the Lighthouse setup)

The following have not been verified yet.

- Restoring the horizontal position together with the height. This was added after the recorded height restore, and the version with it has not run on real hardware. Because it has been verified so few times, the default only records
- How the automatic lock on lying down behaves over a whole night
- How the arrow above the body and the controller beams look, and how easy the dashboard status page is to press

The full checklist is in the [development guide](docs/development.md) (Japanese).

## Requirements

- Windows 10 or later
- SteamVR
- Standable trackers, for the foot direction lock

Height protection, the dashboard tab and updates work without Standable.
[OyasumiVR](https://github.com/Raphiiko/OyasumiVR) and [XSOverlay](https://store.steampowered.com/app/1173510/XSOverlay/) are used when they are running.

## Usage

1. Put `KxSleepKeeper.exe` anywhere and run it. An icon appears in the system tray.
2. If SteamVR is running, the first launch registers the app for SteamVR auto-launch. From then on it starts together with SteamVR and exits when SteamVR exits.
3. To use the foot direction lock, open the KxSleepKeeper tab in the SteamVR dashboard, press "Install driver" under "Driver", and restart SteamVR.
4. Get into your sleeping position, and use "Set direction" in the same tab to choose and save the direction your feet should point.

You can register and unregister the auto-launch from the tray menu.
If you launch it while SteamVR is not running, it does not start SteamVR. It keeps running and registers itself once SteamVR starts.

Every action is available from both the SteamVR dashboard tab and the tray menu.
Settings can be changed under "Settings" in the tab, or by editing the config file and reloading it from the tray menu.
The config, logs and the extracted driver are kept in `%APPDATA%\KxSleepKeeper\`. Logs are split by day.

## Features

The settings and the details of each feature are on separate pages.

### Foot direction lock

With Standable trackers, the feet can end up bent away from the head after you turn over in your sleep.
KxSleepKeeper keeps the direction of the hip and foot trackers at a direction you chose beforehand. Until you choose one, it keeps the direction they had when locked.

- Hold the A button on both controllers for 2 seconds to toggle the lock. The result comes back as haptics
- You choose the direction by pointing a controller toward your feet while lying down. An arrow floats above your body while you do
- With the automatic lock turned on, it locks after you have been lying down for 30 seconds and releases when you sit up
- It can also lock and release together with the OyasumiVR sleep mode

Poses are rewritten by a SteamVR driver. The driver is included in the exe and is switched to the matching version when the app is updated.
The driver is loaded into SteamVR itself, so on a setup you have not used before, try it while you are awake.

Installing and removing the driver, the lock actions and the settings are in [Foot direction lock](docs/foot-anchor.en.md).

### Height protection

When the HMD loses tracking and recovers, KxSleepKeeper compares the standing zero pose of the play space with the one just before tracking was lost and detects a shift in height or horizontal position.
By default it only records the shift. Turn on "Auto restore" in the dashboard tab to put it back where it was just before the loss.

- "Remember height" stores the height and the restore button brings it back by hand. The remembered height is also the target of the automatic restore
- There is a setting to restore automatically only while the OyasumiVR sleep mode is on
- If you move the play space by hand right after tracking recovers, that is told apart from a shift and left alone

See [Height protection](docs/height.en.md).

### Display and notifications inside the HMD

A "KxSleepKeeper" tab appears in the SteamVR dashboard.
Its status page has a "Height protection" section and a "Leg anchor" section, each with its state and buttons.
From the same tab you can open the how-to-use, settings, driver and update pages.
If XSOverlay is running, you are notified inside the HMD when the height is restored and when a manual action finishes.

See [Display and notifications inside the HMD](docs/in-hmd.en.md).

### Updates

KxSleepKeeper checks for a new version at startup and every 24 hours, and shows a balloon when one is available.
You download and apply it from the tray menu or from "Update" in the dashboard tab.

See [Updates](docs/update.en.md).

## Development

Build and test instructions are in the [development guide](docs/development.md) and the code layout is in the [architecture document](docs/architecture.md). Both are written in Japanese.

## License

[MIT License](LICENSE).
Licenses of the software this app depends on are listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
