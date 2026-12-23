# Home Screen, Lock Screen, Live Activities and Control Centre

The ordinary Milk Tap widgets follow the history open in the app. With iCloud sync off on a new phone, they work locally. When two parents connect, either can start, switch or stop the same feed after each phone receives the update.

## Set up each iPhone

1. Open Milk Tap. For a shared history, follow the [partner invitation steps](CloudKit.md) on both phones. The owner and participant choose widget visibility independently. Choose **Show details** when prompted or use **Settings → Lock Screen → Show last feed**. Choose **Live Activities** there too if you want a separate timer card.
2. **Home Screen** — Touch and hold an empty area. Tap **+** on iOS 17 or **Edit → Add Widget** on newer versions. Search for **Milk Tap**, choose **Milk Tap — Compact**, swipe to small, medium or large and tap **Add Widget**.
3. **Lock Screen** — Touch and hold the Lock Screen, authenticate, then tap **Customise → Lock Screen**. Tap below the clock. Search for **Milk Tap** and add **Compact** or both **Left Panel** and **Right Panel** side by side. Tap **Done** and keep this Lock Screen selected.
4. **Control Centre** on iOS 18 or later — Open Control Centre, hold an empty area, tap **Add a Control** and search for **Milk Tap**. Choose **Start Left**, **Start Right**, **Switch Side** or **Stop Feed**. Add each control you want.
5. Tap a side to begin. Authenticate when asked. **Switch** changes sides within the same feed. **Stop** finishes and saves it. Open Milk Tap to discard a timer or edit a completed feed.

Existing Compact and paired widgets keep their identifiers. If you installed **Milk Tap — Sample** in Phase 2.1, remove it and add the ordinary widget. The sample widget has been retired. Sample records stay separate and never become personal feeds.

## What you can see

| Display | Between feeds | During a feed |
| --- | --- | --- |
| Home Screen, small | Last side, time since start, rolling count and duration where space permits, Left and Right | Current side and timer, rolling count, Switch and Stop |
| Home Screen, medium | Last feed and both counts, Left and Right | Current timer and both counts, Switch and Stop |
| Home Screen, large | Both counts, duration, side totals, reminder if enabled, seven days and controls | Current side totals, both counts, seven days, Switch and Stop |
| Lock Screen, Compact | Last side and elapsed time, Left and Right | Current side and total time, Switch and Stop |
| Left Panel | Last side, Left | Current side, Switch |
| Right Panel | Elapsed time, upcoming local reminder when enabled, Right | Total time, Stop |
| Live Activity | Ends on stop or discard | Current side, session timer, both side totals, Switch and Stop |
| Dynamic Island on supported phones | Ends with the activity | Current side and timer when space permits. Hold to expand for totals and controls |
| Control Centre | Start controls enabled | Switch and Stop enabled |

**Elapsed time always counts from the first start.** If one parent starts left at 08:00 and the other stops at 08:25, the completed duration is 25 minutes. At 10:00 both phones should show two hours since the last start. For a three-hour reminder, choosing **Feed start** gives 11:00 and **Feed end** gives 11:25. Each phone controls its own notifications, sound permissions and reminder settings. Changing the reminder anchor leaves the elapsed label unchanged.

## Privacy and availability

- On a new local-only installation, **Show last feed** is on. Turning it off hides previous feed details and the upcoming reminder. Current side, timer and controls remain available during a local feed. A migrated preference with an ambiguous value stays hidden until you choose.
- When the owner first enables personal cloud sync or a participant joins, widgets require a local choice. **Keep hidden** gives an **Open Milk Tap** prompt, disables Control Centre actions and prevents a shared Live Activity. This hides even the presence of a running feed once the display refreshes. The app remains usable. You can change the choice in **Settings → Lock Screen**.
- Anyone nearby may see displayed details. iOS can require authentication, redact private fields, delay a widget refresh or decline a Live Activity. After restarting the phone, unlock it once to make protected storage available.
- Starting a feed locally requests a Live Activity when enabled. For a feed started on the other phone, open Milk Tap and tap **Show Live Activity** when available. A received switch updates an existing activity. Stop or discard ends it. Dismissing a card leaves the timer running. There is no separate Live Activity push service.
- Pausing sync keeps the current history on the device. To end access, use **Settings → Share feeding history → Manage sharing**. The owner can stop sharing and the participant can leave. Once lost access is detected, the participant’s earlier local history returns, the app refreshes widgets and removes the shared activity. The owner keeps the shared history. A phone that is offline or showing a cached view may still display old details.

## Feeding counts on the Home Screen

Tap the count or graph to open [Feeding Trends](FeedingTrends.md). Small widgets use a widget-wide destination outside the buttons. Larger widgets use separate links. The local URL `milktap://trends` contains no history and cannot start or stop a feed. **Show last feed** controls all frequency details. Hidden or unreadable history supplies no counts or graph.

Known starts, 24-hour expirations, day boundaries, reporting midnights and reminders are scheduled from one history snapshot up to 48 hours ahead. A limit on entries protects the extension after a large import. iOS can defer reloads, restrict locked displays or retain older snapshots. Opening the app gives the latest local calculation.

## When devices differ

The widget reads a protected App Group file. The app handles CloudKit. Each tap rechecks the locally displayed revision and privacy permission inside the file lock before making a change. This rejects delayed actions after another update, a privacy change or a leave and rejoin. iOS draws timers from stored dates between refreshes.

Local saves work offline. Connected phones request sync after changes, when brought to the foreground and after connectivity returns. Apple schedules background notifications and widget refreshes. Allow time for both phones to update before handing over. If a button looks stale, open Milk Tap on both phones and check **Settings → Share feeding history → Sync now**. Resume paused sync first. An offline phone can still sound an earlier reminder. If both phones made changes before receiving each other’s updates, check for a prompt to review feeds in the app.

## Physical validation checklist

Use fictional entries in the ordinary tracker on consenting test accounts. These checks require signed hardware. Record iOS version, phone model, permission state and observed delays for each run.

- [ ] On iOS 17, upgrade with Compact installed. Check both panels, each panel alone and all three Home Screen sizes. Restart and unlock once. Confirm a previous sample widget cannot operate ordinary feeds.
- [ ] Check empty, hidden and populated layouts. Try photo wallpaper, dark and light appearances, tinted icons on iOS 18 or later, Always-On Display where available, large text, VoiceOver and Reduce Motion. Verify controls while locked and unlocked.
- [ ] Start left, switch after eight minutes using the Live Activity and stop seven minutes later from the Right Panel. Check one feed, eight minutes left, seven right and 15 total. Verify last side right, elapsed about 15 minutes and duration 15 minutes. Start another feed and check the previous summary on the Home Screen.
- [ ] Try rapid taps on both panels. Stop, start again and try a delayed action from the old screen. Confirm the newer feed is intact.
- [ ] On a Dynamic Island phone, inspect compact, expanded and minimal presentations. Dismiss the activity, relaunch, request it again, discard the feed and check that it ends. Repeat with Live Activities disabled.
- [ ] On iOS 18 or later, check the four Control Centre actions, authentication and enabled states. Compare the same record in the app and widgets.
- [ ] Use two Apple Accounts. Enable details on A only. Confirm B shows no shared side, time or actionable controls until B opts in. Start on A, show the activity on B and stop on B. Check both durations, elapsed times and independent reminders. Repeat with a switch, remote edit, deletion and an offline interval.
- [ ] Revoke widget permission mid-feed and try a delayed tap. End partner access, reconnect the other phone and verify removal of shared details and activity. Check that the earlier local history and its own visibility choice return.

Apple references cover [interactive controls and authentication](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities), [Live Activity lifecycle and background limits](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities) and [Control Centre integration](https://developer.apple.com/documentation/widgetkit/creating-controls-to-perform-actions-across-the-system).
