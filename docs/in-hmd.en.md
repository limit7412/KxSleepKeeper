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
- The state of the foot direction lock and the saved direction
- Recent records (how long tracking was lost, the height difference, and what was done)

The page has cards at the top and one section per feature below them.
The cards show what both features depend on: HMD tracking and the sleep mode.
Below them, "Height protection" is on the left and "Leg anchor" is on the right, each with its current state and its buttons.
While the leg anchor is disabled in the settings, only the "Height protection" section is shown.

The "Height protection" section has these buttons.

- "Auto restore" turns the automatic height restore on and off. It is filled while on. Pressing it saves to the config file right away. Turning it off sets the mode to "Record only"
- "Remember height" and "Restore now" do the same as "Remember current height" and "Restore height now" in the tray menu
- "Forget height" clears the remembered height. It cannot be pressed while nothing is remembered

How the remembered height is used is described in [Height protection](height.en.md).

The "Leg anchor" section has the anchor state, the "Leg anchor direction" band, the button that anchors and releases, "Auto anchor", and "Set direction".
The button that anchors and releases is filled while the legs are anchored.
How to use them is described in [Foot direction lock](foot-anchor.en.md).

If you do not want the tab, turn off "Show this tab in the SteamVR dashboard" under General in the settings and save.
To bring the tab back afterwards, set `dashboard.enabled` to `true` in the config file and choose "Reload config" in the tray menu.

### How to use page

Press "How to use" at the top right of the tab to open a page that explains the controls.
The page has two tabs, "Leg anchor" and "Height". Each shows a figure on the left and short text on the right.

The figures show a person lying down, seen from above at an angle, to illustrate what you see in VR.
The "Leg anchor" figure shows which controllers to hold and where the arrow appears above your body.
The "Height" figure shows the shifted floor and the direction it is restored in.

The figures and the text follow the saved settings.
If you changed the long-press button, the hand or the hold time, the page shows the control after the change, and the figure highlights only the controllers to hold.
If long press or haptics is turned off, or the arrow time is set to 0, that part is left out.
With the "Full freeze" mode, the page says that the pose stays until you release, instead of saying that anchoring only works while lying down.
For height protection, the page explains the current mode (off, record only or restore automatically).

### Settings page

Press "Settings" at the top right of the tab to open the settings page.
It covers the config file items that are meant to be edited by the user.

| Tab | Items |
| --- | --- |
| Height | Mode, seconds to wait after recovery, smallest and largest shift to restore |
| Leg anchor | On/off, anchor mode, following sleep mode, seconds to show the arrow, target tracking system name |
| Controls | Long press on/off, button, hands, seconds to hold, vibration |
| Sleep mode | OyasumiVR integration, check interval |
| Notifications | XSOverlay notifications, port |
| General | Language, log level, update check and channel, whether to show the tab |

Changes do not take effect, and are not written to the config file, until you press "Save".
Some values only make sense as a pair, such as the smallest and largest shift, and this keeps the app from running with only one of them changed.
"Save" writes the config file and applies it at once. Only the language changes on the next start.
If a value is not acceptable, nothing is saved and the reason is shown at the bottom.

"Revert" discards unsaved changes.
If you press "Back" with unsaved changes, the first press only warns you, and a second press discards the changes and goes back.

Numbers are changed with the buttons on either side. Pressing the value itself opens the SteamVR keyboard so you can type it.

If the config file is reloaded while the settings page is open and you have not edited anything, the page switches to the reloaded values.
If you are in the middle of editing, the page keeps your values and tells you at the bottom that the config file changed. Saving then overwrites the file with what the page shows.

### Update page

Press "Update" at the top right of the tab to open the app update page.
You can check for a new version, download it, and apply it without taking off the HMD.
The "Update" button is highlighted while a new version has been found.
See [Updates](update.en.md) for the steps.

## XSOverlay notifications

If [XSOverlay](https://store.steampowered.com/app/1173510/XSOverlay/) is running on the same PC, the following are shown inside the HMD.

- The result of the manual actions (remembering and restoring the height)
- That the height was restored automatically, or that a shift could not be restored

Automatic notifications are silent. When the OyasumiVR integration is enabled, automatic notifications are not shown while sleep mode is on.

| Key | Default | Description |
| --- | --- | --- |
| `xsoverlay.enabled` | `true` | Send notifications to XSOverlay |
| `xsoverlay.port` | `42070` | Port of the XSOverlay WebSocket API |
