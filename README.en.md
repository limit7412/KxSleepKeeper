<img src="docs/images/logo.svg" alt="KxSleepKeeper logo" width="96" height="96">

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
- Lets you change the settings from the settings page of the same tab without taking off the HMD
- Shows how to operate it, following your current settings, on the how-to-use page of the same tab
- Keeps the direction of the Standable hip and foot trackers at the direction they had when locked (requires registering a SteamVR driver)
- Toggles the lock with a long press on the controllers and reports the result with haptics
- Shows an arrow above your body for a few seconds when the lock is set
- Notifies you inside the HMD through XSOverlay when the height is restored and when a manual action finishes
- Reads a config file and reloads it after manual edits
- Writes daily-rotated logs
- Checks for new versions, and downloads and applies them from the tray menu

The following are planned.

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

## Features

The settings and the details of each feature are on separate pages.

### Height protection

When the HMD loses tracking and recovers, KxSleepKeeper compares the standing zero pose of the play space with the one just before tracking was lost and detects a shift in height.
By default it only records the shift. Set `height.mode` to `"restore"` in the config file to restore the original height.
You can also restore only while the OyasumiVR sleep mode is on, or restore by hand from the tray menu.

See [Height protection](docs/height.en.md).

### Foot direction lock

Keeps the direction of the Standable hip and foot trackers at the direction they had when locked.
Hold the A button on both controllers for 2 seconds to toggle the lock.

This feature uses a SteamVR driver. The driver is included in the exe, and you install it from "Driver" on the dashboard tab.
**It has never been run on a real SteamVR setup**, so try it while you are awake.

Installing and removing the driver, the lock actions and the settings are in [Foot direction lock](docs/foot-anchor.en.md).

### Display and notifications inside the HMD

A tab in the SteamVR dashboard shows the status and recent records.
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
