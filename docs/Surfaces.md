# Lock Screen, Live Activities and Control Centre

**Use Milk Tap — Sample for a TestFlight handover.** The Compact widget, both panels, ordinary Live Activity and Control Centre always operate your personal tracker in TestFlight. They work offline. Accepting a partner invitation leaves them on your own history.

## Set up personal controls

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

**Show last feed** hides or reveals the previous side and elapsed time. During a personal feed the current side and timer remain visible. Anyone nearby may see them. Remove the widgets and disable **Live Activities** if you want to keep a timer off this Lock Screen.

Starting a personal feed requests a Live Activity if enabled. If it does not appear, open Milk Tap and tap **Show Live Activity** when available. The saved timer and widgets work independently of the activity.

## Try the sample widget on two iPhones

1. On the two TestFlight installations, use separate Apple Accounts. In **Settings → Partner Sharing**, connect through **Invite Partner** and **Join Partner**. The [CloudKit guide](CloudKit.md) covers the private invitation. Only generated examples and test actions are eligible for sync.
2. On **each** phone, choose **Open sample tracker → Test on this Lock Screen → Allow sample widget**. The switch is off by default and needs a connection to a sample history. Local practice alone does not enable it.
3. In the Lock Screen picker, add **Milk Tap — Sample** below the clock. Look for **SAMPLE** before tapping. Without local permission or a connected history, the widget prompts you to open Milk Tap and offers no feed controls. There are no sample Control Centre buttons or paired panels.
4. Start **Left** on A. Wait until B shows the active sample. To see an activity on either phone, enable **Sample Live Activities**, then tap **Show Sample Live Activity** in that phone’s sample tracker. The Lock Screen card and Dynamic Island are labelled **SAMPLE**. Expand the island for both side totals, **Switch** and **Stop**. A local or remote sample start never opens the activity automatically.
5. Tap **Switch** on B. Wait for A to show Right, then tap **Stop** on A. A received switch updates an existing activity and a received stop or discard ends it. After sync, both widgets should show the last side and time since the original sample start.

The sample clock starts each example at 02:00. The display ticks between steps. Each switch advances the scripted feed by 10 minutes and Stop adds 15 minutes, regardless of how long you waited. With one switch, the saved example ends at 02:25. At simulated 04:00 the elapsed label reads two hours. **Preview a reminder** with a three-hour interval shows 05:00 from **Feed start** or 05:25 from **Feed end**. Starting another sample clears the preview. Each phone chooses independently. These previews never schedule, cancel or replace an audible personal reminder.

## Privacy, updates and delays

Turning off **Allow sample widget** removes sample details and actions on the next widget refresh and ends the sample activity. Pausing sync leaves the local connection in place. To end partner access, use **Remove Partner** or **Leave Sharing**. The owner keeps the samples. The participant's phone hides shared data once it detects lost access. A phone that is offline or showing a cached view may still display old information. iOS may redact fields, require authentication, delay refreshes or decline an activity. Dismissing an activity leaves the timer running.

The widget extension reads the App Group. The app handles CloudKit. Sample controls use a separate intent, revision and file from personal controls. Each tap checks the displayed revision under the local file lock. An old tap cannot stop a newer session already saved on this phone. Offline devices can still make conflicting changes before they receive each other’s updates. The app saves locally first, then requests sync for connected, enabled samples. If a button looks stale, open Milk Tap on both phones and check **Partner Sharing → Sync Now**. Resume paused sync first. Background notifications can be delayed and there is no Live Activity push service.

The optional Debug lab uses its own fictional history, controls and notification scope. It is separate from the TestFlight exercise. Developers switching to or from the lab should dismiss activities, turn off reminders and launch the replacement build to refresh cached views. Keep personal data out of the lab.

## Physical validation checklist

Use fictional records. These checks require signed hardware. Record iOS version, phone model, permission state and observed delays for every run.

- [ ] On iOS 17, upgrade with the existing compact widget installed. Verify it still works. Repeat with the two panels, with each panel alone and after restarting the phone. Unlock once after restart.
- [ ] Between feeds, check the empty, hidden and populated layouts. Try a photo wallpaper, dark and light appearances, Always-On Display where available, large text, VoiceOver and Reduce Motion. Verify labels and tap targets with the phone locked and unlocked.
- [ ] Start left, switch after eight minutes using the Live Activity, terminate the app, then stop after seven more minutes from the Right Panel. Check one feed, 8 minutes left, 7 right and 15 total. Immediately check that the last side is right and the elapsed label is about 15 minutes. Reopen the app and check for stale controls or banners.
- [ ] Repeat with rapid taps on both panels. Stop, start another feed and test a delayed action from the old screen. Confirm the current side, sequence and number of records.
- [ ] On a phone with Dynamic Island, inspect compact and expanded forms, and minimal when another activity is present. Switch several times and compare both side totals. Dismiss the activity, relaunch, request it again, discard the feed and check that it ends. Repeat with Live Activities disabled.
- [ ] On iOS 18 or later, find and add all four Control Centre controls. Check their enabled states, authentication, side switching and stop. Verify the same record through the app and both widget layouts.
- [ ] In TestFlight, add **Milk Tap — Sample** before giving permission. Check the prompt on both phones, then allow only A. Confirm B has no sample details or controls until it opts in. Try the handover above, show B’s activity explicitly and record refresh delays. Repeat offline and reconnect.
- [ ] Check **SAMPLE** in all activity layouts. Revoke permission mid-session and try a delayed tap. Confirm personal records, timers, controls and pending alerts are unchanged. Check that the participant loses shared details after revocation is detected.

Apple references cover [interactive controls and authentication](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities), [Live Activity lifecycle and background limits](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) and [Control Centre integration](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system).
