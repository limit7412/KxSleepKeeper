# Updates

[日本語](update.md) | English

KxSleepKeeper checks GitHub Releases at startup and every 24 hours, and shows a balloon when a new version is available.
It never downloads on its own. The download starts when you choose "Download update" in the tray menu.
The downloaded version replaces the executable on the next start. Choose "Apply update and restart" to switch right away.

## From the dashboard

You can also check, download, and apply from the tab in the SteamVR dashboard.
Balloons are not visible while you wear the HMD, so the "Update" button at the top right of the tab changes to a highlighted color when a new version is found.

Press "Update" to open the update page.
The left side shows the current status (up to date, a new version is available, downloading, ready to apply), the running version, the channel, and the time of the last check.
Two buttons sit at the bottom.

- "Check for updates" checks GitHub Releases right away
- The right button changes its role as the update proceeds. It is "Download" while a new version is available, and becomes "Apply and restart" once the download is done

"Apply and restart" works on the second press.
Applying restarts the app, so the foot anchor is released and the tab disappears and comes back.
The first press only changes the label, so that a mispress before sleep does not release the anchor.

A release with no executable attached cannot be downloaded from this page.
Get it from "Open release page" in the tray menu on the desktop.

## Settings

Set `update.check_enabled` to `false` in the config file to turn the check off.
Set `update.channel` to `"test"` to receive pre-releases as well. The default, `"stable"`, follows stable releases only.
Both can also be changed under General in the settings of the dashboard tab.
"Check for updates" checks even when the automatic check is off.

## Verification and replacement

The downloaded file is verified against the SHA-256 digest that GitHub records for the release asset.
To replace the executable, KxSleepKeeper temporarily creates `KxSleepKeeper.exe.new` and `KxSleepKeeper.exe.old` next to it, so updates cannot be applied in a folder that is not writable.
