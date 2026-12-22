# Updating an existing installation

**Use Update in TestFlight and keep Milk Tap installed.** The ordinary tracker, history, timer, reminders and widgets continue to use the same local file. No import, iCloud connection or partner invitation is needed to update. Deleting the app risks losing local history. The tracker file is excluded from device backups.

## Before and after the update

1. If the current build supports **Settings → iCloud and data → Export Feeding History**, make a [protected copy](Backup.md) of completed feeds. Keep the passphrase separately and verify the file opens. Exports exclude running timers. An in-place update preserves an active timer.
2. Install the update over the previous beta. Keep existing widgets in place. Unlock the phone once after a restart. Open Milk Tap and check **History**, any active side and original start, **Feeding reminders** and **Lock Screen**. If prompted about showing details, choose **Keep hidden** or **Show details**.
3. Check **Settings → iCloud and data → Personal history** shows **On this iPhone**. The new **Partner Sharing** section applies only to generated examples. The sample widget, sample activities and reminder preview have separate local choices.
4. If history is unavailable, unlock the phone, check available storage and use **Try again**. If the problem persists, keep the installation and original file intact. Report the old and new build numbers, iOS version, error and steps without attaching personal records or a private link. Avoid uninstalling, downgrading, creating a replacement log or importing over a failed read.

To change phones, follow [Backup](Backup.md). Signing into iCloud or reconnecting a sample share will not restore the personal log. A phone with no existing tracker starts empty until a protected copy is imported.

## Storage and consent

The existing Spectatore Pty Ltd app and widget retain their identifiers, `com.spectatore.MilkTap` and `com.spectatore.MilkTap.Widget`. Both use `group.com.spectatore.MilkTap`. The installed Compact widget keeps kind `MilkTapTracker`. Left Panel and Right Panel keep `MilkTapTracker.Left` and `MilkTapTracker.Right`.

| History | App Group file | What changes on upgrade |
| --- | --- | --- |
| Personal | `tracker.json` | Existing file and widgets stay local. The Production transport rejects this store, including imported feeds and deletions. |
| Generated exercise | `sharing-samples-v1.json` | Separate, initially empty history. Only this store can connect to the Production `MilkTapSamplesV1` zone after explicit opt-in or invitation acceptance. |
| Optional developer lab | `fictional-lab.json` | Remains separate in the opt-in Debug configuration using `MilkTapFamilyV1` in Development. Release cannot open it as the exercise or migrate it to Production. |

Production CloudKit capability on the host grants no consent to share. The application checks the compiled configuration, resolved settings, store type, filename, zone and generated record format. A copied or renamed personal file fails validation as a sample store. The sample UI has no personal editor or import action. Each active test step has a system-generated clock reference to keep both sample counters ticking. Its displayed feed boundaries come from the script. The reference is removed from the completed example.

The owner reviews the generated history before enabling test sync. If an existing share is detected and local examples would be added, **Keep separate** leaves sync off. A joining participant’s earlier local samples are set aside. Confirmed removal or leaving restores those samples and hides the shared history. Unsent participant changes remain isolated for an authorised rejoin with the same account, owner and zone. Unresolved alternatives remain available for review only. Switching accounts must never transfer that queue to another account. Pausing sync retains membership. An offline phone can retain an older display until it learns of revocation.

Personal upload remains disabled pending resolution of the [privacy requirements](Privacy.md). Enabling partner samples, restoring an export, upgrading a build or changing Apple Accounts cannot opt personal history into sync.

## File compatibility

- **Installed version 2.** The envelope remains version 2. Opening a valid snapshot requires no rewrite. The existing record IDs, mutation lineage, deletion markers, precise segment boundaries, active revision, reminder preferences, widget choice and Live Activity preference survive. Optional exercise metadata is absent in previous personal files. Explicitly hidden details stay hidden.
- **Legacy version 1.** The first reader can be the widget. It migrates valid feeds, deletion markers, mutation IDs and the active session into version 2, preserving the original start, side start and completed segments. It keeps the reminder switch, interval and anchor. The retired service’s account identifier and exchange bookkeeping do not authorise CloudKit or become a new binding. Version 1 had no personal Live Activities switch, so the new preference defaults to enabled subject to system permission.
- **Widget privacy.** A version 1 enabled preference stays enabled. Its disabled value could also have been the old default, so the previous side and time remain hidden until a one-time choice. On a fresh personal installation **Show last feed** defaults on and reminders default off with **Feed start** selected. During a personal feed the ordinary widget can show the current side and timer even with **Show last feed** off. Sample details and sample activities require independent opt-in on each phone.
- **Protected exports.** The personal export still uses the version 1 envelope and `MilkTap.FeedingHistory.v1.personal` scope. Earlier encrypted personal files remain usable with their passphrase. Lab files have a different scope. Generated examples have no export path.

[TrackerStore](../ios/Core/TrackerStore.swift) locks a separate sibling file across readers and writers, including widget access. Only a missing file means new history. Unreadable, malformed, wrong-scope and unknown-version snapshots fail without being replaced. [TrackerState](../ios/Core/TrackerState.swift) validates the migrated snapshot before writing. On iOS a write creates a protected `.new` sibling accessible after first unlock, excludes it from device backup, synchronises it and atomically renames it under the lock. A staging failure leaves the original available for retry.

Version 1 cannot read a migrated version 2 file. If a regression is found, distribute a corrected build that can read the installed format. Never test rollback on a phone holding irreplaceable data.

## In-place upgrade test

Use fictional entries for this regression and retain the previous build’s export outside the app. Run on a signed iPhone with the preceding beta when available. Record build numbers, iOS version and results separately from the [two-phone exercise](Verification.md).

- [ ] On the previous build, create a multi-side feed, edit one record and delete another. Choose a non-default reminder interval and **Feed end**. Hide the previous feed, disable Live Activities where supported and leave an installed Compact widget. Start another feed, switch sides and record the expected original start and side.
- [ ] Update through TestFlight without uninstalling. Before launching the dashboard, inspect the widget. Authenticate as required, then use one supported widget action. Verify the dashboard reads the same timer and original start, with every switch present exactly once. Stop once and check the new row, earlier edit, deletion, next reminder and privacy choices.
- [ ] Repeat with an empty history, a visible previous feed, paired panels and a restart. Check access before and after first unlock. Confirm local recording and editing work in Airplane Mode or with iCloud unavailable.
- [ ] In **Import Feeding History**, verify an incorrect passphrase causes no changes. With the correct one, select **Review history** and inspect the previous export. Cancel once. On a separate fictional test installation, restore and re-import it to check deduplication. Existing edits, deletion markers and timers must be preserved.
- [ ] On the updated build start a fictional personal timer. Run an example under **Open sample tracker**, then test a real private invitation using [TestFlight](TestFlight.md). Verify joining, changing an example and leaving do not alter the personal timer, history, pending personal alert policy or ordinary widget preferences.

[MigrationTests](../ios/CoreTests/MigrationTests.swift) includes fictional files produced by the v1 store at `068c281` and v2 store at `adb49bc`. The tests compare exact IDs and times, read the previous v2 snapshot without rewriting it, reject both versions in the sample store and simulate a failed staging write. [SampleTests](../ios/CoreTests/SampleTests.swift) checks separation and recovery. These fixtures cannot verify TestFlight installation, device protection, widget delivery or real iCloud access.
