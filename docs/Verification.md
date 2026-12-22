# Verification

Use only fictional data for automated, Simulator, device and sharing tests. Keep CI free of signing credentials and private invitations. Commands are in [Release](Release.md). The portable package uses the production Swift domain and file format. Hosted tests use Apple framework objects in Simulator with an in-memory CloudKit transport. These tests do not contact iCloud or simulate APNs delivery.

## Regression map

Numbers refer to the 45 requested regression areas. “Device” means the corresponding OS behaviour still needs manual confirmation even if the underlying code has automated coverage.

| Requested checks | Automated coverage | Remaining device or service checks |
| --- | --- | --- |
| 1–4, 45 · Upgrade, offline, cold start and termination | MigrationTests uses v1 data from the previous build, invalid input and failed staging writes. TrackerTests exercises locking and restart. FeedingFlowTests terminates and reopens the app during a feed. | In-place TestFlight update with installed widgets, restart, protected storage and first unlock |
| 5–12 · Start, switch, stop, paired widgets, side, clocks and intervals | FeedIntentTests, TimingTests, PresentationTests and TrackerTests check stale controls, both projections, repeated switches, original starts, totals, elapsed and intervals. | WidgetKit rendering, authentication, visibility and independent panel refresh |
| 13–17 · Activities, controls, duplicates, stale commands and Undo | FeedActivityTests uses a controlled activity driver. FeedIntentTests checks command eligibility and revisions. HomePresentationTests and PresentationTests cover expiry and invalidation. | ActivityKit start, update, dismissal and expiry, Island sizes and iOS 18 Control Centre |
| 18–24 · Reminders, manual entries, edits, deletion, midnight and DST | ReminderTests checks request sound, identifiers and cancellation races. HistoryFlowTests edits and restores. TimingTests covers midnight and both DST changes. | Audible delivery, permission changes, Focus, silent switch, clock changes |
| 25–30 · First sync, reconnect, replay, conflicts, account and storage | HistoryTests, CloudBoundaryTests and ZoneExchangeTests exercise two stores, token replay, head collision, quota, lost responses, identity changes, delayed acknowledgements, deletion and review. | Real subscriptions, Apple Account switching, offline latency, actual service errors |
| 31–32 · Files, appearance and accessibility | ArchiveTests and ProtectedHistoryTests check exact segments, wrong passphrases, authentication, scope, duplicate and malformed input. PresentationTests and HomePresentationTests check contrast, accessible text and reachability. | Files picker lifecycle, replacement phone, every screen in dark mode, VoiceOver, Reduce Motion |
| 33–34 · Invitations, removal and revocation | InvitationPolicyTests checks metadata rules, revoked status and URL restrictions. HistoryTests checks the consent, join, leave and reauthorisation state transitions. | Resolve a private participant, send and accept CKShare with app open and closed, replay accepted link, remove, leave and revoke |
| 35–44 · Cross-phone sessions, reminders, widgets, offline conflict, recovery, late updates and privacy | HistoryTests, ZoneExchangeTests, FeedIntentTests and FeedActivityTests check handover, different preferences, simultaneous actions, replay, out-of-order pages, replacement and quarantine without a real server. | Signed devices with separate Apple Accounts, pushes, widget changes, reminders, actual convergence and delays |

## Acceptance scenarios

Each row describes expected results. State-level examples use fixed clocks. Store tests exercise the command and persistence path without tapping actual widgets. Run [the surface checklist](Surfaces.md) on iOS 17 and iOS 18 or later, including a Dynamic Island model.

| Scenario | Steps and expected result | Automated evidence | Still manual |
| --- | --- | --- | --- |
| A | 02:10 left → 02:18 right → 02:25 stop. At 04:10 one 15-minute feed, 8 left, 7 right, last right, elapsed 2 hours. Three-hour alerts at 05:10 or 05:25. | Timing, presentation, intent and activity tests | Both layouts and activity ending |
| B | 23:45 left → 23:55 right → 00:10 stop. At 01:45 one 25-minute feed, 10 left, 15 right, elapsed 2 hours. Start-based alert 02:45. | TimingTests | Midnight widget and delivery |
| C | 02:00–02:30 then 05:00–05:20. At 06:00 the gap is 3 hours and elapsed is 1 hour. Delete latest. Previous side returns, elapsed is 4 hours and no overdue alert fires. | Timing, history, intent tests | Widget refresh and delivered notifications |
| D | Start with widget, switch with activity, suspend or terminate, stop with widget, reopen. Check one record, exact totals, no stale timer, side or Undo. | Separate intent, lifecycle, activity and UI tests | End-to-end locked device and app switcher |
| E | B records 02:00 left → 02:10 right → 02:25 stop. At 04:00 both have one 25-minute record, 10 left, 15 right, elapsed 2 hours. | Simulated stores | Both devices with different privacy choices |
| F | A starts 02:00, B switches 02:10 and stops 02:20. One 20-minute record, 10 per side, same ID and original start. | HistoryTests | Separate accounts over CloudKit |
| G | A offline, B finishes a feed, A reconnects. Preserve existing rows, merge once, recalculate local alerts and refresh controls. | Store replay and simulated transport | Network reconnect and push |
| H | Start simultaneously, then repeat with competing switches, stops, overlapping completions and stop versus switch. One active winner, visible preserved alternatives and convergent history. | HistoryTests and ZoneExchangeTests | Real change tags, timing and review UI |
| I | Owner removes partner, repeat with partner leaving. On detection, preserve owner history, restore participant’s private history, hide shared records on all surfaces and quarantine unsent work. Record separately while disconnected. | History and intent tests | Real membership changes, cached UI and rejoin |
| J | A starts from Lock Screen. Wait for B. B switches from widget. Wait for A. A stops from widget. Check both logs, elapsed and alert states. | Two-store intent and simulated transport tests | Real handover latency and authentication |
| K | A has a 3-hour start reminder, B has reminders off. B records from 02:00. A schedules 05:00, B schedules none. A new start cancels A’s pending alert after receipt. | History and reminder tests | Real sound and cancellation timing |

## Two-phone protocol

Follow [CloudKit setup](CloudKit.md) using two signed iPhones on different Apple Accounts. Verify the lab banner, automatic date and time, empty test stores or documented fictional seed data, permissions and battery conditions. Begin with both apps foregrounded, then repeat with phones locked, after suspension, force-quit, offline and reconnect, and with Low Power Mode. Test missed pushes by using **Sync Now**. Check that unavailable iCloud never blocks a local feed.

Record a simultaneous video of both devices against the same clock or synchronise test clocks before each run. For at least five trials per network and app state, log the time the source changes locally, first receiving UI change, first receiving widget change, next alert change, and whether manual refresh or unlocking was needed. Calculate delays relative to the local change. Report median, maximum and timeouts separately. Do not count a manual refresh as automatic delivery. Avoid names, addresses and links in reports.

| Environment | Start A → B | Switch B → A | Stop A → B | Widget and reminder delay |
| --- | --- | --- | --- | --- |
| Signed CloudKit Development on two iPhones | Unmeasured | Unmeasured | Unmeasured | Unmeasured |

No two-phone timings, physical iPhone passes, signed upgrades or live iCloud results can be inferred from an unsigned build or a simulator test.
