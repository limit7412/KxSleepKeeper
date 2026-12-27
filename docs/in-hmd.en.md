# Display and notifications inside the HMD

[日本語](in-hmd.md) | English

There are two ways to check the state of KxSleepKeeper and the result of an action without taking off the HMD.
The SteamVR dashboard tab shows the state when you open it, and XSOverlay notifications tell you when something happens.

## Dashboard tab

A "KxSleepKeeper" tab appears in the SteamVR dashboard.
You can check the following without taking off the HMD.

- HMD tracking state and how many times tracking was lost
- The height protection mode and the remembered height
- The OyasumiVR sleep mode
- Recent records (how long tracking was lost, the height difference, and what was done)

The tab has "Remember current height" and "Restore height now" buttons, which do the same as the tray menu.
Settings cannot be changed from the tab. Edit the config file instead.

Set `dashboard.enabled` to `false` in the config file if you do not want the tab.

## XSOverlay notifications

If [XSOverlay](https://store.steampowered.com/app/1173510/XSOverlay/) is running on the same PC, the following are shown inside the HMD.

- The result of the manual actions (remembering and restoring the height)
- That the height was restored automatically, or that a shift could not be restored

Automatic notifications are silent. When the OyasumiVR integration is enabled, automatic notifications are not shown while sleep mode is on.

| Key | Default | Description |
| --- | --- | --- |
| `xsoverlay.enabled` | `true` | Send notifications to XSOverlay |
| `xsoverlay.port` | `42070` | Port of the XSOverlay WebSocket API |
