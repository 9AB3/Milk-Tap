# Verification

**Release acceptance requires two TestFlight installations and a real private iCloud invitation.** Use fictional entries in the normal tracker on test histories containing no personal information. The devices use their actual clocks and production services. These are expected outcomes. No device results are implied by the blank log or by passing automated tests.

## Two-phone TestFlight acceptance

### Prepare both phones

- Follow [CloudKit setup](CloudKit.md) to check the Production schema, [Release](Release.md) to verify the signed archive and IPA, then [TestFlight](TestFlight.md) for external testing. Record both build numbers and confirm the same candidate is installed. Use in-place updates and preserve any prior installations.
- Use two iPhones on iOS 17 or later with automatic date and time and separate Apple Accounts. A owns the history and B joins it. Keep the devices in the same time zone for the clock examples. Neither phone needs a developer profile, Developer Mode or Family Sharing.
- The **TestFlight email installs the build**. The **private iCloud invitation grants access to the owner's history after acceptance**. Test on authorised accounts. Enabling sync can upload earlier records and an active feed. Do not enable it for an unrelated personal log just to run this checklist.
- On a fresh local-only setup, record one distinct fictional completed feed on each phone. Use different earlier times. Record the counts privately. Close and reopen the app. Open **Settings → iCloud and data**, switch on **iCloud sync** and choose **Keep offline**. Verify both logs remain local, work offline and show no sharing connection. Earlier development or generated sample records must never appear in either log.
- On A enable **Settings → Feeding reminders → Remind me on this iPhone**, allow sound, choose three hours and **Count from → Feed start**. Leave reminders off on B. Record each phone's initial widget privacy and Live Activity choices. These preferences must remain independent.

**Use real elapsed time.** For a short run, pick any current start and wait a few seconds between actions. Compare the observed start, switches and end against a separate clock. For exact historical checks, add or edit a fictional entry using past timestamps and **Adjust seconds** if needed. Editing is a separate check and cannot establish live handover latency. Avoid changing system clocks.

### A · Private invitation and history choice

1. On A enable **Settings → iCloud and data → iCloud sync → Enable sync** and wait for a successful exchange. On a separate local-only run try **Invite Partner → Enable iCloud sync** and confirm **Enable sync** after reviewing what will upload.
2. Use the trials below to test each outcome. Open **Settings → Share feeding history → Invite Partner**. Enter B’s Apple Account email, tap **Invite Partner**, review the recipient and read/write access, then confirm **Invite Partner**. Watch for **Finding Apple Account…**, **Creating private invitation…** and **Preparing invitation…**. Transitions may be brief.
3. Expect **Invitation ready to send** and an automatic iOS share sheet with the private link. A must choose how to send it. If creation fails, expect a persistent explanation and the original contact for correction. **Returning to a blank form or showing only “Up to date on this iPhone” fails this test.** After confirming cancellation, repeat with B’s Apple Account phone number and country code.
4. Use **Send invitation** to send B the current link privately via Messages and again via Mail. With Milk Tap closed, B opens the link in Messages. Expect the app to launch into review. Cancel and verify the original history remains. With the app running, reopen the link from Mail. Check the sender and permissions, choose **Keep separate** and tap **Accept invitation**. If routing fails, record the failure and test **Join Partner → Review invitation** with the pasted link separately.
5. Check the connection and last successful sync on both phones. B sees A’s earlier feed without B’s distinct local entry. Choose **Keep hidden** at the widget privacy prompt on each phone. Confirm details stay hidden and reminders remain independent. Record the delay before A learns of acceptance. A successful local exchange cannot confirm delivery to B.
6. After F, repeat with **Merge copies**. Confirm B’s eligible completed entries appear once and the owner retains copies after B leaves. Also try joining with a local feed running. The app must preserve it and require B to finish before switching histories.

#### Invitation regression trials on signed phones

Use only controlled accounts and fictional histories. Record outcomes without links or contacts. Run the failure trials first. Cancel any pending test invitation on A before starting another creation trial. An unsent link can still be pending.

| Trial | Expected result | Observed |
| --- | --- | --- |
| Malformed contact, A’s own account or an unregistered test address, then **Sync now** | Inline reason and next step persist after sync. **Copy technical details** contains only fixed diagnostic labels and available service codes. Check Production, database, stage and applicable record type. No personal data appears. | |
| Interrupt connectivity during creation, then reconnect | A failure remains visible or the saved invitation is recovered. **Check invitation** before retrying. No duplicate invitation appears. | |
| Confirm while a normal sync is in progress | The request waits and runs once. Either the sheet opens or the invitation section explains the failure. | |
| Close the sheet without sending, sync and relaunch A online | **Invitation ready to send** returns. **Send invitation** reopens the sheet. **Copy invitation link** lets A paste the same link privately. | |
| Complete a sharing activity on A | **Waiting for partner** appears. **Send invitation again** reuses the link. No delivery claim. Use **Check invitation** before and after acceptance. | |
| Lose connectivity during the first shared pull after successful acceptance | B sees **Synchronisation failed** with details and can retry with **Sync now** without accepting twice. Once online, verify the owner's complete history appears. | |
| A sends the first link, then uses **Cancel invitation** and confirms before B accepts | After cancellation, B cannot use that link to join. A keeps all records and can invite again. | |
| New invitation by phone, then open from Messages and Mail | Cold and warm launches both require review. No shared records appear before acceptance. Verify the same flow while suspended. | |

### B · One parent completes a feed

B starts **Left**, taps **Switch**, then **Stop**. Observe on A before each next action. Both histories should gain exactly one row. For a full-length check use the following example or equivalent offsets from a current start.

| Event | Expected result on both phones |
| --- | --- |
| B starts at 02:00 | Active left timer from the original start. A's previous reminder is cancelled on receipt. |
| B switches at 02:10 | Right is current. Total elapsed includes the ten minutes on the left. |
| B stops at 02:25 | One completed feed, 10 minutes left and 15 right. Total 25 minutes, last side right. |
| At 04:00 | Elapsed is two hours on both phones. A's reminder is due at 05:00. B remains silent. |
| A selects **Feed end** | A's reminder moves to 05:25. The elapsed time still uses 02:00. B's settings are unchanged. |

Return A to **Feed start**. Check the next reminder after editing or deleting the latest feed. Verify that reconnecting or opening the app cannot replay a past alert.

### C · One session across phones

1. A starts **Left** at 08:00. Observe presentation and the cancellation of any prior reminder. Wait for the active session to reach B. Confirm the side and elapsed duration agree.
2. B taps **Stop** at 08:25. Check both phones show exactly one new 25-minute left-side feed. At 10:00 the time since start should be two hours. A's three-hour start-based reminder should be due at 11:00. Check the result survives relaunch and another sync.
3. On B edit the completed feed’s time. Confirm the change reaches A. Close and reopen both apps, sync and verify the same shared history and corrected time on both phones.
4. Repeat with a switch. A starts, B switches when the timer arrives, then A stops after receiving the switch. Confirm the first start survives both device changes, the per-side totals add to the duration, and both copies agree. Reverse the roles on a second trial.

### D · Offline recovery

Record both counts. Disconnect A from cellular data and Wi-Fi. B starts and stops a feed. Confirm B saves immediately. Verify A can still open its existing log and a manual refresh gives a connection status. Reconnect A and observe automatic recovery before bringing it to the foreground or tapping **Sync now**. Both histories must converge with one additional record and all earlier entries intact.

Repeat with the writer offline. Close and reopen the app before reconnecting. Confirm the saved edit and **Changes pending** persist until acknowledgement. Retry exchange twice to check for duplicate rows and reappearing deletions. Try offline overlapping sessions separately and review the preserved choices.

### E · Widget handover and activity

1. Follow [widget setup](Surfaces.md). Start with the ordinary **Milk Tap — Compact** widget below the clock. Start with shared Lock Screen details hidden on both phones. Confirm sensitive details stay hidden after refresh. Choose **Show last feed** separately on both phones for the handover. Record any unlock or authentication needed.
2. A starts **Left** from the Lock Screen. Wait for B's widget to show the running feed. B taps **Switch** there. After A shows right, A stops via the widget. Verify one new completed row on each phone. Record automatic updates separately from any assisted by unlock, opening the app or manual sync.
3. Repeat with **Left Panel** and **Right Panel**, and the supported small, medium and large Home Screen layouts. Check original-start elapsed time, last side and completed duration where displayed. During a feed compare active side and total duration before and after a switch. Recheck after editing, deleting and restoring an entry.
4. Enable **Live Activities** where allowed and start another feed on A. On B use **Show Live Activity** if available. A remote start alone need not create one automatically. Confirm remote changes update an existing activity and that a stop or discard ends it. Check local privacy changes and any cached display delay on each phone.

### F · Access ends

On A choose **Settings → Share feeding history → Manage sharing → Remove partner** and confirm with **Stop Sharing**. Observe B online, then repeat with B offline during revocation. Record the delay until B detects lost access. An offline phone can still display cached information. After detection, B must return to its previous local history. Verify the distinct earlier B entry is present, shared data is hidden on refreshed displays, and stale controls cannot alter the restored history.

Confirm A keeps the shared history. Add a new entry on A and confirm it stays inaccessible to B, including through the old link. Both local trackers must still function offline. After another connection, repeat with **Manage sharing → Leave sharing** on B. Separately, pause **iCloud sync** and verify membership is retained while changes queue. Pausing alone does not revoke access.

### Phase 3 feeding trends

Use authorised fictional histories. Update in place and leave existing widgets installed. Check the [shared setting](CloudKit.md) before the two-phone trials.

| Trial | Expected result | Observed |
| --- | --- | --- |
| Upgrade during a feed, switch twice and stop | The original start survives. Both eligible counts rise only once. Discarding a subsequent start removes it. | |
| Set 6 am and add a 5:50–6:15 am feed, then choose midnight | The entry and its full duration move to the later reporting day. Actual start, end, alarm and rolling count stay unchanged. | |
| Wait across a boundary and an exact 24-hour expiry without recording | The appropriate live metric updates. Record WidgetKit delay separately. | |
| Browse empty, previous and current months, including January | Arrows and swiping the heading work. Future months are unavailable. Tapping or dragging on the graph and using the day arrows select matching entries. | |
| Edit, delete and undo an overnight feed, then restore a protected export | Home, selected day, average, chart and widgets agree with unique sessions. Each next-date entry is labelled. | |
| Use all three Home Screen sizes, turn details off and restart while locked | Tapping counts opens trends without a timer action. Buttons still work after authentication. Hidden counts and graphs disappear. Check privacy in tinted mode as well. | |
| Set A to 5:30 am. Change B's device time zone, then sync | Both show the same named zone, grouping and month. Reminders and privacy remain independent. | |
| Set both phones offline, change both preferences and create a feed, then reconnect and reopen | Both converge on one setting and one copy of the feed. Leaving restores the original private preference. Check that pending invitations also survive upgrades. | |
| Enable VoiceOver, Reduce Motion, large text and dark mode | Counts, day selection, editor, picker and timer controls remain understandable and reachable. | |

## Physical test log

Use one real-time reference and the same units on both phones. Keep reports free of names, Apple Account details, invitation URLs, passphrases, payloads, personal logs and identifying screenshots. Record only observable events. Use **unobserved** where a surface was hidden and **timeout** where an expected update failed to appear within the observation window.

| Build and revision | Date and time zone | A and B models / iOS | Network / power / permissions | Observation window |
| --- | --- | --- | --- | --- |
| | | | | |

Copy a row for each action and trial. Record first visible changes in wall-clock time, with seconds or finer precision. For D also record when connectivity returns. Measure app and Lock Screen delivery in separate trials if needed.

| Test / trial / action | Direction and receiver state | Tap | Local change | Remote app | Remote widget | Remote activity | Local reminder | Unlock, reconnect, open or Sync now time | Outcome |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| A · Confirm invitation | A | | | | | | | | |
| A · Open link | A → B | | | | | | | | |
| A · Accept | B → A | | | | | | | | |
| B · Stop | B → A | | | | | | | | |
| C · Start | A → B | | | | | | | | |
| C · Stop | B → A | | | | | | | | |
| C · Switch | B → A | | | | | | | | |
| C · Stop | A → B | | | | | | | | |
| D · Reconnect | B → A | | | | | | | | |
| E · Widget switch | B → A | | | | | | | | |
| F · Remove | A → B | | | | | | | | |

Compute delivery delay for each surface from the source’s local change. For offline runs also report time from reconnection. Separate automatic updates, foreground activation, unlock, manual **Sync now**, timeouts and failures. An intervention ends the unassisted observation window. Verify convergence after any recovery. For a performance report repeat each condition at least five times and give the observed count, median, maximum and timeout count per path. Start with both apps in the foreground. Repeat with the receiver locked, suspended, force-quit and relaunched, and in Low Power Mode. Include Wi-Fi and mobile data. iOS may defer background delivery. A successful manual refresh gives no evidence of push latency.

## Additional physical regressions

- **Invitation lifecycle.** Check a previously accepted link, revoked or expired access, an old sample invitation, the wrong account and unavailable iCloud. No invalid link should connect a history. Try **Join Partner → Reconnect to an accepted share** on a replacement phone with the original account. Use controlled accounts for identity changes. Never sign someone out of a personal phone solely for this check.
- **Offline conflicts.** Race starts, switches, stops and a switch against a stop. Expect one authoritative timer or completion. A stop wins against a racing switch. Check **Review possible duplicate feeds** for preserved alternatives or overlaps. Try **Keep both** or **Save as a separate feed** when offered. Pending changes surviving revocation must stay isolated until an authorised rejoin under the same account and zone.
- **Edits and deletes.** Tap a completed feed and correct its side or time on A. Verify it changes on B. Delete a different fictional entry from B, then use **Undo** while available. Confirm both histories converge. A stale command cannot revive a deletion. Try **Discard feed** separately. Verify neither a completed row nor an old running timer reappears.
- **Standalone operation.** Complete the [upgrade test](Upgrade.md) and [surface checklist](Surfaces.md). Without enabling iCloud, run offline, relaunch during a feed, add a missed feed, edit, delete, undo and exercise stale controls. Check light and dark appearance, VoiceOver, large text, Reduce Motion and one-handed reach. Include iOS 17, iOS 18 or later and a Dynamic Island model.
- **Audible alerts.** On A enable a short interval with sound. On B finish a feed. After receipt on A, check that only A schedules and receives a single alert. Repeat with B starting another feed before the due time. The alert should cancel on A when that start arrives. Record any alert delivered before the remote update arrived. Test denied permission, Focus, Silent Mode, both anchors, reminder edits and changes to the latest shared entry.
- **File recovery.** Use fictional data and the [backup guide](Backup.md). Review the warning before importing into a connected history. Verify cancellation, duplicate handling, wrong passphrases and preservation of a running feed. Never attach a real encrypted export to feedback.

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

This retains the original regression numbering. The checks now cover consent-based personal history. The device log above is the place to record observed results for this build.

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
| 13 | Sample isolation | SampleTests and MigrationTests check store and record boundaries. DistributionTests rejects the old sample-only archive and IPA | No earlier sample records or share invitations accepted |
| 14 | Upload eligibility | CloudBoundaryTests and HistoryTests check the production store, account, zone, binding and eligibility | Confirm consent and private Production zone in A |
| 15 | Invitation creation | InvitationPolicyTests checks private access. OwnerInvitationTests covers saved results, delayed links, recovery, resending, invalid recipients and duplicate prevention. InvitationFailureTests checks safe errors | Real participant lookup, save and delivery in A |
| 16 | Acceptance | InvitationPolicyTests checks one acceptance, permissions, failed joins and delayed zone availability. HistoryTests checks joining | Apple acceptance and actual membership in A |
| 17 | Cold launch | InvitationPolicyTests exercises cold-launch inbox routing to review | Open link with app completely closed |
| 18 | Running app | InvitationPolicyTests exercises scene, application and pasted-link inbox paths | Running and suspended OS callbacks |
| 19 | Revocation | InvitationPolicyTests rejects removed status. HistoryTests checks isolation and authorised rejoin | F including delayed detection |
| 20 | Apple Account change | ZoneExchangeTests interrupts a pull. HistoryTests blocks cross-account replay | Real account notification on controlled hardware |
| 21 | Missing iCloud | CloudBoundaryTests covers signed-out errors and standalone operation | Unavailable service and local recovery |
| 22 | Remote start | HistoryTests and ZoneExchangeTests transfer the active record | C, E and observed push delay |
| 23 | Remote switch | Same suites verify shared original start and segment change | C and E on both displays |
| 24 | Remote completion | Same suites verify matching completed segments and totals | B and C on signed devices |
| 25 | Simultaneous actions | HistoryTests and ZoneExchangeTests exercise competing starts, switches, stops and conditional write collisions | Race both phones and review alternatives |
| 26 | Offline conflict | HistoryTests preserves overlaps and competing timers for review | Resolve in the ordinary tracker and refresh both |
| 27 | Duplicates | HistoryTests and ZoneExchangeTests replay mutations and lost acknowledgements. ArchiveTests checks repeated imports | Repeat D and refresh after relaunch |
| 28 | Delayed sync | HistoryTests checks reordered pages and late acknowledgements. CloudBoundaryTests checks background timeout completion | Measure automatic and assisted delivery separately |
| 29 | Widget refresh | FeedWidgetSharingTests and FeedIntentTests check projections after external starts, edits and deletions | WidgetKit rendering after start, switch, edit, delete and disconnect |
| 30 | Live Activities | FeedActivityTests exercises local activation, update and end plans with a controlled driver | ActivityKit, lock and Island behaviour in E |
| 31 | Independent reminders | ReminderTests checks requests and cancellation. HistoryTests uses different preferences | B, C and separate local sound checks |
| 32 | Original start | TimingTests, PresentationTests and HistoryTests cover anchors, elapsed, intervals, midnight, daylight saving and switches | Compare all visible surfaces |
| 33 | Partner removal | HistoryTests exercises local disconnect and recovery | Owner removal, participant leave and old link in F |
| 34 | Privacy preference | MigrationTests, HistoryTests and FeedWidgetSharingTests check preserved choices and local opt-in | Locked device, cached displays and redaction |
| 35 | Restore | ArchiveTests and ProtectedHistoryTests check duplicate, malformed and protected files. HistoryTests exercises offline replay and recovery on another phone | Earlier export in Files and authorised replacement phone |
| 36 | Subscription failure | CloudBoundaryTests injects registration failure, checks warning, queue preservation and retry | Private and shared subscriptions, recovery after a missed push |
| 37 | Network interruption | ZoneExchangeTests injects network failure. CloudBoundaryTests checks status text | D, retry after connectivity returns |
| 38 | Full iCloud storage | ZoneExchangeTests injects quota failure. CloudBoundaryTests checks recovery guidance | Observe a real quota error if available without filling a tester’s storage |
| 39 | Stale widget action | FeedIntentTests and FeedWidgetSharingTests check replay, changed revisions, rejoining and hidden projections | Rapid locked taps after a newer local snapshot |
| 40 | Exclude lab | Compile guards, ExportTests, DistributionTests and CloudBoundaryTests check incompatible flags, modes and stores | Confirm Release settings, signed bundles and absence of the lab in TestFlight |
