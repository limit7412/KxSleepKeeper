# KxSleepKeeper

[日本語](README.md) | English

KxSleepKeeper is a Windows background app that keeps your foot direction and play space height in place while you sleep in VR.

When you sleep in VR, the estimated hip and foot trackers drift as you turn over and your feet end up pointing somewhere unexpected, and the floor height can change after the HMD loses tracking and recovers.
KxSleepKeeper starts together with SteamVR and aims to correct these while you are asleep.

## Status

Development has just started, and none of the corrections are implemented yet.
What exists today is the skeleton of the background app that the features will be built on.

- Stays in the system tray
- Starts when SteamVR starts and exits when SteamVR exits
- Reads a config file and reloads it after manual edits
- Writes daily-rotated logs
- Checks for new versions, and downloads and applies them from the tray menu

The following are planned.

- Locking the foot direction (implemented as a SteamVR driver)
- Restoring the height when tracking is lost and recovered
- Settings and status in the SteamVR dashboard

## Requirements

- Windows 10 or later
- SteamVR

## Usage

1. Put `KxSleepKeeper.exe` anywhere and run it. An icon appears in the system tray.
2. If SteamVR is running, the first launch registers the app for SteamVR auto-launch. From then on it starts together with SteamVR.

You can register and unregister from the tray menu.
If you launch it while SteamVR is not running, it does not start SteamVR. It keeps running and registers itself once SteamVR starts.

The config, logs and the generated vrmanifest are written to `%APPDATA%\KxSleepKeeper\`.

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
