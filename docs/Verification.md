# Verification

## Automated checks

Use a clean checkout. Capture the commit, Xcode version, simulator runtime and phone OS with each result. Use fictional feeds throughout.

| Check | What it verifies |
| --- | --- |
| `swift test --package-path ios` | Timer boundaries, storage across processes, stale commands, corruption handling, reminders, undo, conflict handling and sync transport |
| `scripts/test-ios.sh` | App and extension compilation, notification requests, App Intent command handling, account behavior with isolated test doubles, offline relaunch, editing and undo |
| GitHub Actions → iPhone | Swift suite, unsigned Release build for a generic iPhone, Simulator tests and light/dark screenshots using a disposable history |
| GitHub Actions → Backup API | Python dependencies, lint, formatting, PostgreSQL 16 migrations, authorization, deletion and concurrent sync |
| `backend/tests/test_native_contract.py` | On Linux with Swift, the actual client and FastAPI exchange JSON for two stores, replayed writes, recovery and deletion |

The Swift integration test substitutes the network connection and uses simulated Apple responses. It exercises the same Swift encoding, decoding, merge and persistence code as the app. Apple token validation tests sign fictional identities using temporary keys. No production account or real records are used.

## Recorded results

- Swift 6.1.2 on Linux passed all 19 portable tests with complete concurrency checks and warnings treated as errors. The [first Xcode run](https://github.com/9AB3/Milk-Tap/actions/runs/50786337277) passed those 19 tests on macOS, two app tests and the offline simulator relaunch and undo test.
- The unsigned Release app and embedded extension compiled for generic iOS hardware. An initial expanded UI test could not locate the deletion confirmation. The revised editor uses a distinct Delete button in a native alert. Check the [latest iPhone run](https://github.com/9AB3/Milk-Tap/actions/workflows/ios.yml) for the full simulator result. A signed archive and device checks are still required.
- The [API workflow](https://github.com/9AB3/Milk-Tap/actions/runs/50788433851) passed 34 tests with PostgreSQL 16, including the cross-language sync probe and protection against accidental registration after deletion. The same suite passed locally against PostgreSQL 16.2. Ruff lint and format checks passed.
- A local Uvicorn smoke test used temporary signing and encryption keys and an isolated PostgreSQL instance. Alembic upgraded twice successfully. Health returned 200 with caching disabled. An unauthenticated sync returned 401. This check did not contact Apple's token endpoints or a hosted Render instance.

## Manual sign-off on a physical iPhone

These checks are **pending**. Record the build, hardware, OS, result and any reproduction steps. Include a small display, a current iPhone and an iOS 17 device where available. Do not attach personal health records, Apple credentials or private notification content to bug reports.

### Lock Screen and timer

- [ ] Install the signed app and verify that the app and extension can read the same App Group. Add the rectangular widget once. Switch Lock Screens and switch back. Confirm it remains available after multiple feeds.
- [ ] With the device locked, tap Left. Verify authentication behavior with Face ID or passcode, including cancellation. Confirm a cancelled action records nothing. Complete a single-side feed with Stop. Record the actual tap and unlock sequence and whether the app opened.
- [ ] Repeat offline with the app terminated. Start left at 02:10, switch at 02:18 and stop at 02:25. Check that the elapsed display continues through the switch. Relaunch midway and check the original start. Confirm one 15-minute row with 8 minutes left, 7 minutes right and right last. Repeat after restarting the phone and unlocking once.
- [ ] Double tap Switch and Stop during a delayed refresh and check that old controls cannot modify a new segment. Try the same controls inside the app. Check the discard confirmation for an accidental start.
- [ ] Check last-feed details are hidden by default and visible only after opting in. Check iOS privacy redaction and the dimmed Always-On Display if available. Test VoiceOver control order, side announcements and timer values. Confirm legibility with larger text, high contrast, Reduce Motion, light and dark appearance and landscape.

### History and notifications

- [ ] Add a missed feed spanning midnight. Correct a side, insert and remove a switch, adjust seconds and try out-of-order times. Verify a single row under the start day, accurate totals, overlap warning and invalid-time rejection. Delete and undo. Relaunch and check persistence.
- [ ] With the acceptance feed above, choose a three-hour interval. Expect **05:10** from the start and **05:25** from the end. Starting a feed at **05:00** must cancel the earlier request. A side switch must leave it cancelled.
- [ ] Use a one-minute interval for delivery testing. Verify one audible alert with permission and sound enabled, both foregrounded and locked. Check denied permission, disabled sounds, Focus, Silent Mode, permission changes in Settings, time zone changes and daylight saving transitions. Do not assume an alert can bypass system restrictions.
- [ ] Edit, delete, restore and sync the latest feed. Confirm the reminder is recalculated, never duplicated and never replayed for a past due time. Verify another iPhone with reminders disabled stays quiet.

### Cloud recovery

- [ ] Use a dedicated Apple test identity against the approved HTTPS service. Register by signing in, recover on a second phone, then verify the same feed IDs and timestamps after retrying an interrupted upload. Keep the app open on reconnect. A feed saved solely through the widget waits for the app to run.
- [ ] Make conflicting edits offline. Sync both phones and check the server version wins with a visible notice. Delete offline, reconnect and verify no resurrection. Undo a deletion and verify both devices converge.
- [ ] Sign out offline. Verify local access remains, another account cannot receive the history and erasing a local copy requires confirmation. Try Apple authorization revocation and an expired session. Test account deletion after a fresh sign-in, check session invalidation on the second phone and erase remaining local copies there.
- [ ] Verify encrypted database contents, log redaction, access controls and a restore drill with the operator. Confirm a restored backup cannot reactivate deleted sessions or expose removed records. Repeat the main flows on the TestFlight build.
