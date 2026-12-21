<img src="ios/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="" width="92">

# Milk Tap

Milk Tap is a native iPhone breastfeeding tracker for iOS 17 and later. Tap **Left** or **Right** to start, then **Stop** to save. **Switch** changes sides inside the same feed. A single-side feed takes two control taps, plus any authentication required by iOS.

[Product brief](Milk-Tap-Brief.md) · [Setup, Render and TestFlight](docs/Release.md) · [Test record and device checklist](docs/Verification.md) · [Backup API](backend/README.md)

## Try it

Open [ios/MilkTap.xcodeproj](ios/MilkTap.xcodeproj) in Xcode 16 or later, select **MilkTap** and run on an iPhone simulator. No server or Apple account is needed for offline tracking. For a signed phone, follow [the App Group setup](docs/Release.md#2-sign-both-targets).

- **Lock Screen** — Hold the Lock Screen, unlock, then choose Customize → Lock Screen → Add Widgets → Milk Tap. Pick the rectangular widget once. Settings → Show last feed is off by default. The running timer uses the system clock display.
- **History** — Review the latest feed, next reminder and daily log. Tap a row to correct the side, start, switches or end. Add feed records a missed feed. Undo reverses a recent save, edit or deletion.
- **Reminders** — In Settings, enable reminders on the iPhone that should make a sound. Pick an interval from one minute to 24 hours and count from the first start or the end. A new feed cancels the previous reminder. Notification permission, Focus and Silent Mode affect delivery.
- **Backup** — With an HTTPS server configured, open Settings → Account and backup and sign in with Apple. Use the same Apple Account on the other iPhone. Open the app on both devices to sync. Only completed feeds sync. Each device keeps its own timer, reminders and widget preference. The default build leaves the server URL blank.

## How it works

| Directory | Responsibility |
| --- | --- |
| [ios/Core](ios/Core) | Timestamp-based feed segments, reminder rules, durable history and sync versions |
| [ios/Shared](ios/Shared) | App Group access, authenticated App Intent and one pending local notification |
| [ios/Widget](ios/Widget) | WidgetKit Lock Screen extension, independent of the app process |
| [ios/App](ios/App) | SwiftUI tracking and editing, settings, Sign in with Apple, Keychain and cloud client |
| [backend](backend) | FastAPI, SQLAlchemy, Alembic, PostgreSQL and encrypted backup |
| [scripts](scripts) and [workflows](.github/workflows) | Simulator tests, appearance captures, release compilation and database CI |

A switch closes one segment and starts the next at the same instant. The app and widget serialize edits with a separate file lock and replace the protected snapshot atomically. A segment revision rejects stale Switch and Stop commands. A regular widget stays available between feeds, so this version needs no time-limited Live Activity.

A stable feed ID and separate mutation ID make retries safe. An offline edit remains queued until the server acknowledges it. A server version conflict keeps the accepted server copy and shows a notice in Account and backup. Deletion markers keep an old phone from adding a deleted record again. Changed records upload in batches of 100. The server returns a full account snapshot. This favors a simple first release for one user's history. Test larger histories before expanding the scope.

An open app syncs on local history changes, foreground entry, network recovery, manual refresh and periodic checks. A widget can save without launching the app. Those changes wait for the app to run before upload. If another phone is offline or suspended it can still sound a locally scheduled alert until it syncs. Enable reminders on one phone only.

## Development

```sh
swift test --package-path ios
# macOS with Xcode and a simulator
scripts/test-ios.sh
```

The [backend guide](backend/README.md) covers Python setup, PostgreSQL integration tests, the wire protocol and secrets. The [release guide](docs/Release.md) covers signing, physical-device verification, service deployment, archive checks and TestFlight.

**Public repository.** Use fictional data. Keep Apple keys, signing material, local configuration, database URLs and real records out of source control. The proposed [Render Blueprint](render.yaml) includes paid plans. Review it and obtain approval before applying it.
