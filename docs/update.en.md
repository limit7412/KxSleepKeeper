# Updates

[日本語](update.md) | English

KxSleepKeeper checks GitHub Releases at startup and every 24 hours, and shows a balloon when a new version is available.
It never downloads on its own. The download starts when you choose "Download update" in the tray menu.
The downloaded version replaces the executable on the next start. Choose "Apply update and restart" to switch right away.

Set `update.check_enabled` to `false` in the config file to turn the check off.
Set `update.channel` to `"test"` to receive pre-releases as well. The default, `"stable"`, follows stable releases only.

The downloaded file is verified against the SHA-256 digest that GitHub records for the release asset.
To replace the executable, KxSleepKeeper temporarily creates `KxSleepKeeper.exe.new` and `KxSleepKeeper.exe.old` next to it, so updates cannot be applied in a folder that is not writable.
