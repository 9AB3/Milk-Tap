# Verification

**Release acceptance requires two TestFlight installations and a real private iCloud invitation.** The following checks describe expected outcomes. The blank log records physical results separately from automated coverage. Personal feeding history stays on each phone. Use only the generated examples for sharing and only fictional entries for personal-tracker regression tests.

## Two-phone TestFlight acceptance

### Prepare both phones

- Follow [CloudKit setup](CloudKit.md) to verify the Production schema and [Release](Release.md) to verify the signed archive, exported IPA and processed TestFlight build. Complete the [external TestFlight steps](TestFlight.md) for beta review and tester assignment. Record the actual build number on each device.
- Use two ordinary iPhones running iOS 17 or later, both with automatic date and time. A is the owner and B the participant. Each signs into iCloud with their **own** Apple Account. Install the same build through TestFlight. No development profile, device registration, Developer Mode, separate IPA, Mac or Milk Tap login is needed on either side.
- The **TestFlight invitation installs the build**. The **private invitation in Milk Tap connects the sample history**. Opening the app alone must leave personal history offline. In **Settings → Partner Sharing**, check for **Generated samples only** and **Open sample tracker**. Stop if the development lab appears.
- Record the initial sample count on each phone. For a first run, use an empty owner sample history. On B, before joining, optionally use **Open sample tracker → Right → Stop** once in local practice. This distinct 15-minute example should return in F. Leave no running sample before joining. Preserve existing data on repeat runs and compare count changes against the starting history.
- Leave both sample widgets and activities off initially. In **Sample tracker**, enable **Preview a reminder** on A, choose **Every 3 hours** and **Count from → Feed start**. Leave the preview off on B. This is a local calculation. It requests no sound or notification permission. Record personal notification and display preferences separately without collecting feed details.

**Two clocks are in use.** Each example starts at simulated 02:00 on a new sample day. Each **Switch** advances the script by 10 minutes and **Stop** adds 15 minutes. The active counter ticks locally from the shared step time between taps. Waiting longer does not extend the saved segments. The standard example shows 04:00 after completion. You can run all steps now. Leave both iPhone clocks alone and measure network delays with a separate real clock.

### A · Private invitation

1. A opens **Settings → Partner Sharing → Invite Partner**. If offered, choose **Enable test sync**, read the disclosure and confirm. Wait for sync to finish. A should only proceed if the displayed sharing arrangement is the intended one.
2. A enters B’s Apple Account email or phone in **Email or phone**, taps **Create private invitation**, reviews who can read, change and delete current and future examples, then confirms **Invite Partner**. Expect **Invitation pending**. Use **Send private invitation** to reach B through Messages, AirDrop or another supported private destination.
3. B opens the iCloud invitation, reviews **Join Partner → Shared test history** and chooses **Accept invitation**. If link routing fails, record the failure, then try **Settings → Partner Sharing → Join Partner**, paste the private link and tap **Review invitation**. Record this as a separate recovery path.
4. Check **Connected to** on both devices, with the available name or generic partner label. Verify both can open the same sample history, with B’s local practice example set aside. Personal timers and history must be unchanged. Record any delay before A learns of acceptance. **Last synced** alone only describes the last exchange on that device.

### B · B completes one feed

B opens **Open sample tracker** and taps **Left**, **Switch**, then **Stop**. Observe each step on A before continuing. Check the following on both phones after the final exchange.

| Check | Expected value |
| --- | --- |
| New completed rows | One on each phone, same sample number in this sequential run |
| Clock and range | 04:00 with a 02:00–02:25 feed |
| Left then right | 10 minutes left, 15 minutes right, 25 minutes total |
| Last side and elapsed | Right, 2 hours since the original start |
| A’s sample reminder | 05:00. Changing **Count from** to **Feed end** gives 05:25 and leaves elapsed at 2 hours |
| B’s sample reminder | Preview remains off. Neither phone schedules a sample alert |

Return A to **Feed start**. Confirm personal reminder settings and upcoming personal alerts remain independent.

### C · One session across phones

1. A taps **Left**. Confirm A’s previous reminder preview clears to **None**. B should see **Feeding on the left**, start 02:00 and a ticking counter.
2. B taps **Switch** once. Wait for A to show right with the original 02:00 start and 02:10 step. Check the counter includes the first 10 minutes.
3. A taps **Stop**. Check both histories gain exactly one sample with the same range, sides, totals and elapsed as in test B. Reopen both apps, refresh and check that the timer stays stopped and the count holds.

### D · Offline recovery

Record both counts. Disconnect A completely, including Wi-Fi. B starts and stops a new example. Confirm it saves on B immediately. With A offline, verify its existing log opens and any attempted refresh gives a useful connection status. Restore A’s connectivity and observe automatic recovery before opening the app or tapping **Sync Now**. Both histories must converge with one extra record and every earlier row intact. Repeat with the **writer** offline, relaunch it before reconnecting and verify **Changes pending** survives until the write is acknowledged. Repeat the refresh to check for duplicates.

### E · Lock Screen handover

1. Add **Milk Tap — Sample** below each Lock Screen clock using the [widget guide](Surfaces.md). Look for **SAMPLE**. With permission off expect **Open Milk Tap** and no side, timer or commands. In **Sample tracker → Test on this Lock Screen**, turn on **Allow sample widget** on A only. Check B remains hidden, then enable it on B.
2. A taps **Left** on the sample widget. Wait for B’s sample widget to show the active left side. B taps **Switch** there. Wait for A to see right. A taps **Stop** there. Authenticate if prompted. Record each unlock, app opening or manual sync needed. If an app refresh was necessary, record a recovered handover separately from an automatic widget handover.
3. Verify one more matching completed row on each phone. Check last side right and 2 hours elapsed in the refreshed sample widgets. The ordinary Compact, Left Panel, Right Panel and Control Centre must continue to reflect personal state only.
4. On a repeat, while a sample runs, enable **Sample Live Activities** on B, allow Live Activities in iOS if needed and tap **Show Sample Live Activity**. Verify an existing activity follows a switch on A, shows the sample label and ends on receipt of **Stop** or **Discard sample**. Check that disabling **Allow sample widget** mid-session hides details and ends the sample activity on that phone. Record iOS rendering delays. A remote start alone should never create an activity.

### F · Access ends

A opens **Settings → Partner Sharing → Manage Sharing → Remove Partner** and confirms. Allow B to receive the change, then bring B online and use **Sync Now** if needed. Record the delay until loss of access is detected. An offline device can still display cached content. Once detected, B must return to its prior local sample history, lose shared controls and see no shared sample details after refresh. A keeps the shared examples. Add another example on A and confirm it stays inaccessible to B, including through the old link. Check both personal trackers still work offline. Repeat the connection and have B use **Manage Sharing → Leave Sharing** instead. Turning off **iCloud sync** only pauses exchange and retains membership.

### Physical test log

Use one real-time reference and the same units on both phones. Keep reports free of names, Apple Account details, invitation URLs, passphrases, payloads, personal logs and identifying screenshots. Record only observable events. Use **unobserved** where a surface was hidden and **timeout** where an expected update failed to appear within the observation window.

| Build and revision | Date and time zone | A and B models / iOS | Network / power / permissions | Observation window |
| --- | --- | --- | --- | --- |
| | | | | |

Copy a row for each action and trial. Record first visible changes in wall-clock time, with seconds or finer precision. For D also record when connectivity returns. Measure app and Lock Screen delivery in separate trials if needed.

| Test / trial / action | Direction and receiver state | Tap | Local change | Remote app | Remote widget | Remote activity | Preview | Unlock, reconnect, open or Sync Now time | Outcome |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A · Accept | B → A | | | | | | | | |
| B · Stop | B → A | | | | | | | | |
| C · Start | A → B | | | | | | | | |
| C · Switch | B → A | | | | | | | | |
| C · Stop | A → B | | | | | | | | |
| D · Reconnect | B → A | | | | | | | | |
| E · Widget switch | B → A | | | | | | | | |
| F · Remove | A → B | | | | | | | | |

Compute delivery delay for each surface from the source’s local change. For offline runs also report time from reconnection. Separate automatic updates, foreground activation, unlock, manual **Sync Now**, timeouts and failures. An intervention ends the unassisted observation window. Verify convergence after any recovery. For a performance report repeat each condition at least five times and give the observed count, median, maximum and timeout count per path. Start with both apps in the foreground. Repeat with the receiver locked, suspended, force-quit and relaunched, and in Low Power Mode. Include Wi-Fi and mobile data. iOS may defer background delivery. A successful manual refresh gives no evidence of push latency.

## Additional physical regressions

- **Invitation lifecycle.** Repeat A with B running, suspended and fully closed. Cancel the review first. Check **Resend Invitation**, **Cancel Invitation**, a previously accepted link, revoked or expired access, the wrong account and unavailable iCloud. No invalid link should connect a history. Test an already accepted share on a replacement phone with **Join Partner → Reconnect to an accepted share**. Use controlled accounts for identity changes. Never sign a tester out of a personal phone solely for this check.
- **Offline conflicts.** Race starts, switches, stops and a switch against a stop. Expect one authoritative active timer or one completion for the same session. A stop wins against a racing switch. Check **Review possible duplicate feeds** for preserved alternatives or overlaps. Try **Keep both** or **Save as a separate feed** where offered. Verify unsent changes survive a pause. After revocation they should stay isolated until the same account rejoins the same authorised history. Review alternatives require an explicit decision.
- **Edits and deletes.** Use **Swap example sides**, **Delete sample**, then **Deleted examples → Restore sample** for the intended number. Refresh both phones after each. A stale action must not revive a deletion. Try **Discard sample** separately and confirm neither a completed row nor an old running timer reappears.
- **Standalone operation.** Complete the [upgrade test](Upgrade.md) and [surface checklist](Surfaces.md). With fictional personal records, run offline, relaunch during a feed, add a missed feed, edit, delete, undo and exercise stale controls. Check light and dark appearance, VoiceOver, large text, Reduce Motion and one-handed reach on the smallest supported screen. Include iOS 17, iOS 18 or later and a Dynamic Island model.
- **Audible alerts.** In a fictional personal history enable **Remind me on this iPhone**, allow notification sound and choose a short interval. Check a single audible alert, both anchors, cancellation on a new start, editing the latest entry, denied permission, Focus and Silent Mode. Exercise B–E with a pending personal alert and verify sample actions do not replace or cancel it. A sample preview cannot verify real notification delivery.

Use these fixed-clock examples for the personal timing regression. Reproduce equivalent intervals with fictional dates. Avoid changing a phone’s clock during cloud tests.

| Personal example | Expected result |
| --- | --- |
| Left 02:10, right 02:18, stop 02:25 | At 04:10 elapsed is 2 hours. Total 15 minutes, 8 left and 7 right. Three-hour reminders use 05:10 or 05:25 according to anchor |
| Left 23:45, right 23:55, stop 00:10 | At 01:45 elapsed is 2 hours. Total 25 minutes, 10 left and 15 right. Start-based alert at 02:45 |
| 02:00–02:30 and 05:00–05:20 | At 06:00 the start interval is 3 hours and elapsed is 1 hour. Delete the latest. The earlier side returns, elapsed becomes 4 hours and the overdue three-hour alert stays unscheduled |

## Automated verification map

Run from the repository root. The [Swift package](../ios/CoreTests) exercises the domain and disk format. The [Python checks](../ios/scripts/test_verify_archive.py) use synthetic signing fixtures. The disposable codesign probe needs macOS.

```sh
swift test --package-path ios
swift test --package-path ios -c release
python3 ios/scripts/test_verify_archive.py -v
```

The [iPhone workflow](../.github/workflows/ios.yml) defines an unsigned generic iPhone Release build and a separate Debug lab compile. On macOS with the iOS SDK and an installed iPhone Simulator, [scripts/test-ios.sh](../scripts/test-ios.sh) runs archive checks, [hosted XCTest](../ios/AppTests) and [UI tests](../ios/UITests). Hosted cloud tests use in-memory records or a simulated zone. The package’s release optimisation does not compile the iOS targets. Verify the CI result for the exact commit and check both signed products in the manual [Codemagic workflow](../codemagic.yaml).

Numbers match Phase 2.1, section 18. Each row names the automated check and the evidence still required for that build.

| # | Area | Automated check | Remaining evidence |
| --- | --- | --- | --- |
| 1 | Release compilation | iPhone workflow builds both targets for generic iOS and inspects products and flags | Successful Xcode run for this revision and signed build |
| 2 | Standalone offline | TrackerTests, FeedingFlowTests and HistoryFlowTests cover persistence, relaunch and editing | Airplane Mode, protected storage and real Lock Screen |
| 3 | Production configuration | CloudBoundaryTests checks mode resolution. ExportTests checks both targets | Processed Release build and Production service |
| 4 | Container | CloudBoundaryTests and DistributionTests check the configured identifier | Signed entitlements, profile and Production console |
| 5 | Invalid container | Both suites reject wrong, omitted or unresolved values at their respective boundaries | Verify the actual resolved build |
| 6 | Production APNs | DistributionTests checks the host entitlement, its profile and widget separation | Registration and real silent delivery |
| 7 | Development entitlements | DistributionTests rejects Development cloud, APNs and debug entitlements | Inspect final archive and IPA |
| 8 | Archive | SignedEntitlementsTests, OfflineBoundaryTests and DistributionTests exercise signature parsing, profiles, identity, versions, manifests and bundle structure | Apple Distribution trust and actual archive |
| 9 | Export | ExportTests and DistributionTests check options and independently inspect a fixture IPA | Verify the exported, re-signed IPA before upload |
| 10 | External eligibility | ExportTests rejects internal-only export and checks manual source and publishing controls | App Store Connect processing, compliance, beta review and allocation |
| 11 | Existing history | MigrationTests loads prior v1 and v2 fixtures and simulates failed staging | In-place TestFlight upgrade |
| 12 | Running timer | MigrationTests checks exact original starts, revisions and completion. FeedingFlowTests relaunches | Upgrade and first unlock with an active timer |
| 13 | Sample isolation | SampleTests, SampleSurfaceTests and SampleIsolationTests check files, records, controls and personal timer independence | A–F with differing preferences |
| 14 | Upload eligibility | CloudBoundaryTests and SampleTests reject personal sessions, tombstones, misrouted stores and altered examples | Check consent and isolated Production zone in A |
| 15 | Invitation creation | InvitationPolicyTests constructs a private zone-wide share with public access disabled | Real participant lookup, save and delivery in A |
| 16 | Acceptance | InvitationPolicyTests checks metadata, status, permissions and link policy. HistoryTests checks joining | Apple acceptance and actual membership in A |
| 17 | Cold launch | InvitationPolicyTests exercises cold-launch inbox routing to review | Open link with app completely closed |
| 18 | Running app | InvitationPolicyTests exercises scene, application and pasted-link inbox paths | Running and suspended OS callbacks |
| 19 | Revocation | InvitationPolicyTests rejects removed status. HistoryTests checks isolation and authorised rejoin | F including delayed detection |
| 20 | Apple Account change | ZoneExchangeTests interrupts a pull. HistoryTests blocks cross-account replay | Real account notification on controlled hardware |
| 21 | Missing iCloud | CloudBoundaryTests covers signed-out errors and standalone operation | Unavailable service and local recovery |
| 22 | Remote start | SampleTests and ZoneExchangeTests transfer the active record | C, E and observed push delay |
| 23 | Remote switch | Same suites verify shared original start and segment change | C and E on both displays |
| 24 | Remote completion | Same suites verify matching completed segments and totals | B and C on signed devices |
| 25 | Simultaneous actions | HistoryTests and ZoneExchangeTests exercise competing starts, switches, stops and conditional write collisions | Race both phones and review alternatives |
| 26 | Offline conflict | HistoryTests and SampleTests preserve overlaps and competing timers for review | Resolve from the sample UI and refresh both |
| 27 | Duplicates | HistoryTests and ZoneExchangeTests replay mutations and lost acknowledgements. ArchiveTests checks repeated imports | Repeat D and refresh after relaunch |
| 28 | Delayed sync | HistoryTests checks reordered pages and late acknowledgements. CloudBoundaryTests checks background timeout completion | Measure automatic and assisted delivery separately |
| 29 | Widget refresh | SampleSurfaceTests and FeedIntentTests check projections after external mutations | WidgetKit rendering after start, switch, edit, delete and disconnect |
| 30 | Live Activities | FeedActivityTests uses a controlled driver. SampleSurfaceTests checks explicit activation, update and end plans | ActivityKit, lock and Island behaviour in E |
| 31 | Independent reminders | SampleTests and ReminderTests separate previews from personal requests and cancellation. HistoryTests uses different preferences | B, C and separate local sound checks |
| 32 | Original start | TimingTests, PresentationTests and SampleTests cover anchors, elapsed, intervals, midnight, daylight saving and switches | Compare all visible surfaces |
| 33 | Partner removal | HistoryTests and SampleTests exercise local disconnect and recovery | Owner removal, participant leave and old link in F |
| 34 | Privacy preference | MigrationTests, SampleTests and SampleSurfaceTests check preserved choices and local opt-in | Locked device, cached displays and redaction |
| 35 | Restore | ArchiveTests and ProtectedHistoryTests check duplicate, malformed and protected files. ZoneExchangeTests restores deleted samples and replays history on a fresh store | Earlier export in Files and authorised replacement phone |
| 36 | Subscription failure | CloudBoundaryTests injects registration failure, checks warning, queue preservation and retry | Private and shared subscriptions, recovery after a missed push |
| 37 | Network interruption | ZoneExchangeTests injects network failure. CloudBoundaryTests checks status text | D, retry after connectivity returns |
| 38 | Full iCloud storage | ZoneExchangeTests injects quota failure. CloudBoundaryTests checks recovery guidance | Observe a real quota error if available without filling a tester’s storage |
| 39 | Stale widget action | FeedIntentTests and SampleSurfaceTests reject replay, wrong scope, changed revision and lost permission | Rapid locked taps after a newer local snapshot |
| 40 | Exclude lab | Compile guards, ExportTests, DistributionTests and CloudBoundaryTests check incompatible flags, modes and stores | Confirm Release settings, signed bundles and absence of the lab in TestFlight |
