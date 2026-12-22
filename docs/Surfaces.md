# Lock Screen, Live Activities and Control Centre

## Set up an iPhone

1. Open Milk Tap once. In **Settings → Lock Screen**, choose whether to show the last feed and whether to allow Live Activities. Check the corresponding iPhone settings too. A new standalone installation shows the last feed by default. An upgrade with an ambiguous old preference hides it until you choose.
2. Touch and hold the Lock Screen, authenticate, then tap **Customise → Lock Screen**. Tap the widget area below the clock. Search for **Milk Tap**.
3. Choose **Milk Tap — Compact**, or add **Milk Tap — Left Panel** and **Milk Tap — Right Panel** side by side. Remove another widget if necessary. Close the picker, tap **Done** and keep this Lock Screen selected. Existing compact widgets retain their original identifier.
4. On iOS 18 or later, add controls separately. Open Control Centre, hold an empty area, tap **Add a Control** and search for **Milk Tap**. Choose **Start Left**, **Start Right**, **Switch Side** or **Stop Feed**. Add each control you want.
5. Tap a side to begin. Authenticate when asked. Use **Switch** for a new side in the same feed. **Stop** finishes and saves it. The main app also supports these actions.

| Display | Between feeds | During a feed |
| --- | --- | --- |
| Compact | Last side and time since the first start, Left and Right | Current side and total time, Switch and Stop |
| Left Panel | Last side, Left | Current side, Switch |
| Right Panel | Time since the first start, upcoming local reminder time when enabled and visible, Right | Total time, Stop |
| Live Activity | Ends on stop or discard | Current side, session timer, both side totals, Switch and Stop |
| Dynamic Island on supported phones | Ends with the activity | Letter for current side, timer when space permits. Hold to expand for totals and buttons |
| Control Centre | Start controls enabled | Switch and Stop enabled |

A 25-minute feed that just finished started 25 minutes ago. Changing the reminder anchor never changes this display. iOS formats the elapsed time and draws the timers from stored dates. The app does not send a cloud event per second.

## Privacy and availability

The standalone **Show last feed** switch controls the previous feed. The current side and time appear during an active feed. When joining someone else’s history in the fictional sharing lab, opt in on this phone before displaying the shared side, times or Live Activity. Hidden details leave the basic start or switch and stop controls available. iOS may redact private fields, require unlocking, or disallow actions on the Lock Screen. Anyone able to see the controls may infer whether a feed is underway.

A start on this phone requests a Live Activity if enabled. If a partner started the feed, open the app and tap **Show Live Activity** when available. A received switch or stop updates an existing local activity. A silent CloudKit change alone cannot request a background start here. There is no Live Activity push service. iOS may decline, end or dismiss an activity. Reopening the app will not resurrect a dismissed activity without a local request. The ordinary widgets and the saved timer continue to work independently.

Each control carries the revision of the screen that produced it. The action checks that revision again inside the App Group file lock. Old taps cannot stop a newer session or replay a completed start. Saving locally precedes the host app’s request to sync. Reloads of the two panels, Control Centre and the receiving phone are independent. If a button appears out of date, wait for the refresh or open the app. Background execution and delivery are scheduled by iOS. An offline phone can still alert until it receives the new state.

The fictional lab and the offline build keep separate files, button scopes and notification identifiers. Use dedicated test devices with fictional histories. A newly installed binary cannot retract an already displayed notification or force iOS to discard cached views before it runs. Dismiss test activities and turn off test reminders before switching builds. Launch the replacement build once to refresh the widgets and clear old activity and notification state. Keep real feeding data out of the lab.

## Physical validation checklist

Use fictional records. These checks require signed hardware. Record iOS version, phone model, permission state and observed delays for every run.

- [ ] On iOS 17, upgrade with the existing compact widget installed. Verify it still works. Repeat with the two panels, with each panel alone and after restarting the phone. Unlock once after restart.
- [ ] Between feeds, check the empty, hidden and populated layouts. Try a photo wallpaper, dark and light appearances, Always-On Display where available, large text, VoiceOver and Reduce Motion. Verify labels and tap targets with the phone locked and unlocked.
- [ ] Start left, switch after eight minutes using the Live Activity, terminate the app, then stop after seven more minutes from the Right Panel. Check one feed, 8 minutes left, 7 right and 15 total. Immediately check that the last side is right and the elapsed label is about 15 minutes. Reopen the app and check for stale controls or banners.
- [ ] Repeat with rapid taps on both panels. Stop, start another feed and test a delayed action from the old screen. Confirm the current side, sequence and number of records.
- [ ] On a phone with Dynamic Island, inspect compact and expanded forms, and minimal when another activity is present. Switch several times and compare both side totals. Dismiss the activity, relaunch, request it again, discard the feed and check that it ends. Repeat with Live Activities disabled.
- [ ] On iOS 18 or later, find and add all four Control Centre controls. Check their enabled states, authentication, side switching and stop. Verify the same record through the app and both widget layouts.
- [ ] In the signed fictional sharing lab only, use separate Apple Accounts. Start from phone A’s widget, wait for B, enable B’s activity locally and switch from B’s widget. Stop on A after it receives the switch. Record the time from each tap to each corresponding refresh. Repeat offline and reconnect. Verify each phone’s own reminder and privacy choices and check removal of shared details after revocation is detected.
- [ ] Switch from the lab to the offline build using fictional test devices. Confirm no test feed, stale activity, reminder or delayed tap enters the other store. Test the reverse transition too.

Apple references cover [interactive controls and authentication](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities), [Live Activity lifecycle and background limits](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) and [Control Centre integration](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system).
