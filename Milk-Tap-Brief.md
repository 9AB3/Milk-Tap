# Milk Tap | iPhone app brief

Build Milk Tap, a native iPhone breastfeeding tracker for someone who has one hand free and may be feeding in the dark. The main interaction should take two taps for a single-side feed, one to start and one to finish, with iOS authentication as required.

Use the [9AB3/Milk-Tap repository](https://github.com/9AB3/Milk-Tap) and the **Milk Tap** Render project in the **Spectatore** workspace. The repository is public. Use fictional test data and keep credentials, signing material and real feeding records out of source control. Render can host the account and sync service. The iPhone app and widget need an Apple build and signing environment.

## Required features

- Let the user add a Lock Screen widget once and keep it on their chosen Lock Screen between feeds.
- Record the side, start time and duration of each feed. Make the log easy to review in the app.
- Let the user choose the interval for an audible iPhone reminder after the last feed.
- Include account registration and sign-in so a user can recover their history on another device.

## Recommended first version

| State | Lock Screen | What happens |
| --- | --- | --- |
| Ready | **Left** · **Right** | Tapping a side saves the start time immediately. If space allows, show the last side and time since the last feed. |
| Feeding | Current side and elapsed time, **Switch** · **Stop** | Switch ends one side and starts the other at the same instant. Stop saves the full feed and returns to the ready state. |

Keep the widget usable with VoiceOver, distinct labels and generous tap areas. Never rely on color alone. Make the last-feed information optional for privacy. Include a short guide to adding the widget and equivalent controls in the app.

**History.** Open the app to the most recent feed and next reminder, followed by a log grouped by day. Show one row per feed with a breakdown by side. Let the user add a missed feed, correct times or sides, and undo an accidental entry.

**Reminders.** Recommend counting from the first start time, with an option to count from the end. Show the exact next reminder time. Schedule a single local notification with sound on the chosen iPhone. Cancel stale alerts when a new feed begins and recalculate after stops, edits, deletions, sync or settings changes. Switching sides stays within the same feed. Avoid duplicate or overdue alerts when restoring history. Explain notification permission, Focus and Silent Mode. The user chooses the interval.

**Accounts.** Start with Sign in with Apple for registration and return visits. Use authenticated per-user storage on Render with PostgreSQL, encrypted connections and account deletion. Save locally first so logging works offline after setup. Sync changes when connectivity returns and prevent retries from creating duplicate feeds. Assume one user's history across devices for the first release. Caregiver sharing can be a separate feature.

## First milestone

Prototype the Lock Screen flow on a physical iPhone before building the backend. A suggested baseline is iOS 17+, SwiftUI, WidgetKit, App Intents and an App Group for shared local storage. Persist timestamps so a timer survives app termination. Use system-rendered elapsed time. A Live Activity is optional during a feed and expires, so the widget must work independently.

Apple lets users add and remove widgets. Widget buttons require authentication and device unlock, though the app can remain closed. Verify the actual tap experience, layout, VoiceOver behavior and notification delivery on device. Record which tests ran and which still need a device or Apple signing access.

## Acceptance example

1. Start on the left at 2:10 am, switch at 2:18 am and stop at 2:25 am.
2. History shows one 15-minute feed with 8 minutes left and 7 minutes right. The last side is right.
3. With a sample three-hour interval, the next reminder is 5:10 am from the start or 5:25 am from the end. Starting a new feed at 5:00 am cancels the old reminder.
4. Repeat offline, close the app mid-feed and reopen it. Verify the original start time survives. Reconnect, sign in on another iPhone and confirm the feed appears once with the same times.

## Apple references

- [Interactive widgets and authentication](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)
- [Displaying elapsed time in a widget](https://developer.apple.com/documentation/widgetkit/displaying-dynamic-dates)
- [Scheduling local notifications](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app)
- [Live Activity limits](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)
