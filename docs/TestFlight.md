# External TestFlight and partner testing

**The TestFlight email installs the app. The private iCloud invitation gives one partner access to feeding history after acceptance.** Use separate Apple Accounts. No shared password, Family Sharing membership or Milk Tap account is needed.

This build can send actual feeding history to iCloud with consent. To try the workflow privately, use test histories containing only fictional entries. Enabling sync on an existing installation can include the history already on that phone. If you want to keep those records local, leave sync off and decline invitations.

## Prepare the build for beta review

1. Follow [Release](Release.md) to start **Milk Tap | TestFlight** on `feature/milk-tap-ios` in Codemagic. Confirm the App Store Connect upload succeeded. Verify the [Production schema](CloudKit.md) and complete the [privacy assessment](Privacy.md) before requesting review. The publisher accepts responsibility for the compliance assessment. There is no independently verified Apple approval for this use of iCloud.
2. As the Account Holder, an Admin or an App Manager, open [App Store Connect](https://appstoreconnect.apple.com/apps) → **Apps → Milk Tap → TestFlight**. Under **Builds → iOS**, select the processed version and build. Confirm the build has no **Internal** label. Older internal-only builds cannot be converted by changing their group. Use a fresh build from the updated workflow.
3. Resolve any **Missing Compliance** or processing issues. The app uses Apple's CryptoKit and CommonCrypto for passphrase-protected exports. Follow [Apple's export compliance guidance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/) for the actual binary and distribution regions. Supply any required documentation. Do not assume an exemption.
4. Under **Additional → Test Information**, choose the language, enter the beta description and a monitored feedback email, and complete the review contact fields. Supply current policy and support URLs as requested. Use the drafts below after matching them to the candidate. No Milk Tap username or password is required. Explain the optional iCloud requirement in the notes. Never supply a personal Apple Account password, verification code or private invitation link.
5. Apple requires an internal group before an external group can be created. Reuse the existing internal group or create one if absent. The partner can stay an external tester without any App Store Connect role.
6. Select **+** next to **External Testing**, enter a group name such as **Partner testing** and choose **Create**. Keep the group private. Open the group, choose **Add Builds** or **+** beside Builds, select iOS, the version and the verified build, and click **Add**.
7. Enter **What to Test**. Leave **Automatically notify testers** unselected to retain manual control. Check the review notes and contact details. When ready, choose **Submit Review** for TestFlight App Review. The first build submitted for external testing requires review. Apple may offer **Start Testing** for later builds that need no further review. Follow the displayed status. This action concerns the beta only.
8. Wait for approval or instructions from Apple. If rejected, inspect the review message, correct the issue and request review again. Do not invite testers on the assumption that a build has passed.

## Invite the partner and install

1. When external testing is available, open the external group's **Testers** section. Click **+**, choose the option to add a new tester, enter the intended partner's email and confirm the invitation. Keep public links disabled. For manual notification, open **TestFlight → Builds → iOS** and click **Notify Testers** on that build when offered. Confirm the intended group and recipients first.
2. Each parent installs [TestFlight](https://apps.apple.com/app/testflight/id899247664) from the App Store on an iPhone running iOS 17 or later. An existing internal tester can use the same build via their internal group. Otherwise invite each person as an external tester. Each uses their own Apple Account.
3. Open the invitation email on the iPhone, accept it in TestFlight and choose **Install** or **Update**. Use **Update** over the installed beta to preserve its data. Avoid uninstalling or downgrading. Confirm both phones show the same build number. A TestFlight build can be tested for up to 90 days.
4. Confirm each phone is signed into iCloud with its own account and has iCloud access enabled for the app. Use the in-app steps below. The email used for TestFlight can differ from the address associated with the partner's iCloud account.

## Choose local, private or shared tracking

- **Local only** — Leave iCloud sync off and decline partner invitations. The ordinary tracker, history, widgets and reminders work offline.
- **Private iCloud history** — Open the gear icon → **Settings → iCloud and data → iCloud sync**. Read the disclosure and choose **Enable sync** only if you want existing and future feeds, including any active timer, stored in your Apple Account. If iCloud already has a partner, choose **Keep separate** to leave sync off. Choose **Sync and share** only if you intend to add this phone’s records to that shared history.
- **Shared tracking** — Follow the steps below. Both people can start, switch, stop, edit and delete feeds in the same history. An edit or deletion affects both phones after sync. The owner controls who has access. Each phone chooses its own reminders and Lock Screen visibility.

## Feeding frequency

Tap either home count to open [Feeding Trends](FeedingTrends.md). Verify the start minute in **Settings → Feeding preferences**, the monthly graph, the historical editor and all three Home Screen sizes. For connected histories the owner seeds the reporting time zone. Both partners can change the day start after the [schema update](CloudKit.md). Run the [device trials](Verification.md#phase-3-feeding-trends).

## Connect two iPhones in Milk Tap

1. **Owner** — Open **Settings → Share feeding history → Invite Partner**. If prompted, choose **Enable iCloud sync**, review the disclosure and tap **Enable sync**. This can upload existing history before you invite anyone.
2. **Owner** — Enter your partner's **Apple Account email or phone number**, including the country code for a phone number. Tap **Invite Partner**, check the recipient and confirm **Invite Partner**. You are granting read/write access to all earlier and future feeds, including the active timer. Both people can edit, export and delete records.
3. **Owner** — Watch for **Finding Apple Account…**, **Creating private invitation…** and **Preparing invitation…**. When the private link is ready, the iOS share sheet opens. Choose Messages, Mail, AirDrop or another available destination and send the link only to your partner. Milk Tap does not send an email automatically. Closing the sheet leaves the invitation pending.
4. **Partner** — Finish any active local feed. Open the private link on the invited iPhone. Alternatively, expand **Settings → Share feeding history → Join Partner**, paste the **iCloud invitation link** and tap **Review invitation**. Check the sender and permissions. Choose **Keep separate** to set your earlier log aside or **Merge copies** to share copies of completed feeds. The owner keeps shared copies after you leave. Tap **Accept invitation** to connect or cancel to stay on your own history.
5. **Both phones** — In **Settings → Share feeding history**, check the partner connection and last successful sync. Return to the main tracker. Start on one phone, wait for the active timer to arrive, then switch or stop it on the other. See [the two-phone checks A–F](Verification.md).
6. When asked about widget privacy on each phone, choose **Keep hidden** or **Show details**. Anyone nearby may see visible details. To change the choice later, open **Settings → Lock Screen → Show last feed**. With details visible you can also choose **Live Activities**. Follow [widget setup](Surfaces.md). Check **Remind me on this iPhone** on each phone. Changing the reminder anchor never changes time since the feed started.

### Recover or end a connection

- If an update is late, check connectivity, open Milk Tap and use **Settings → Share feeding history → Sync now**. A pending change stays on its originating phone until acknowledged. The sync time refers to a local exchange. Check the receiving phone before relying on its widget, timer or next alert.
- **Invitation ready to send** means there is a usable private link. **Waiting for partner** follows a completed share activity on this phone. Neither status proves receipt. Choose **Send invitation** or **Send invitation again** to open the share sheet, or **Copy invitation link** to paste it privately. Use **Cancel invitation** for a wrong recipient and verify cancellation before inviting anyone else. If you closed Milk Tap, reopen it online and check for the pending invitation.
- If creation fails, read the message in **Share feeding history**. Correct the contact if needed. After a lost connection or missing link use **Check invitation** before trying again. For TestFlight feedback, use **Technical details → Copy technical details** and the [investigation steps](SharingTroubleshooting.md). A successful feed sync cannot confirm an invitation.
- For an expired or revoked link, ask the owner for a new invitation. An already accepted participant can use **Join Partner → Reconnect to an accepted share** with the original Apple Account.
- Turning off **iCloud sync** on a connected phone pauses exchange. It does not revoke partner access or erase existing cloud records. To end access, the owner opens **Settings → Share feeding history → Manage sharing** and chooses **Remove partner → Stop Sharing**. The participant can choose **Manage sharing → Leave sharing** and confirm. Bring both phones online to verify the change.
- The owner retains the shared history. The participant returns to their earlier history after loss of access is detected. An offline phone may still display cached information. Copies previously exported or saved elsewhere cannot be withdrawn. Confirm any intended edits have synced before leaving.

## Draft TestFlight information

### Beta App Description

Milk Tap is a one-handed breastfeeding tracker for iPhone. Start on either side, switch sides and save a feed. Review and correct earlier entries, use Lock Screen widgets and choose local reminders. The tracker works offline.

You can keep your records on one iPhone or opt in to iCloud sync. A private invitation lets one partner see and change your shared history, including active timers. Either of you can start a feed and the other can finish it. Each phone has its own reminder and display settings. Updates can take time when a phone is offline or in the background.

### What to Test

Use fictional entries for the beta checks. Real history already on a phone can be uploaded if you enable sync. Leave it off if you want that history to stay local.

Start a feed, switch sides and stop. Check the duration, last side and time since the first start. Edit a saved feed and try Undo. Record a feed offline and reopen the app to check it was saved.

For a handover, use two iPhones with different Apple Accounts. In Settings → Share feeding history, invite your partner. Close the share sheet, reopen Milk Tap and choose Send invitation to send the private link. Review it on the other phone and choose whether to keep earlier records separate. After acceptance, start Left on one phone. When the timer arrives, switch or stop from the other phone. Check that both histories show one feed. Try a widget handover, brief loss of connectivity, Sync now, and removing or leaving the share.

Report device models, iOS versions, build number, steps and delays. Please omit personal feeding details, exports, account information, private invitation links and identifying screenshots from feedback.

### TestFlight App Review notes

Milk Tap records manually entered breastfeeding times, breast sides, side changes and durations. It has no HealthKit integration, separate account system or developer-operated server. Local tracking works without signing in. For a one-phone test use Left, Switch and Stop on the home screen, then tap the saved history row to edit it. Please use fictional entries on test devices.

The optional iCloud feature handles actual feeding records. On a new installation, sync requires confirmation in Settings → iCloud and data → iCloud sync → Enable sync, or acceptance of a private invitation. Existing and future feeds, including the current timer, edits and deletions, can sync. The app uses Apple's production CloudKit private and shared databases. It grants no public database or public link access. The owner can grant one partner read/write access to all earlier and future shared feeds. The feeding day start and named reporting time zone sync with the history. Counts are calculated locally. Each iPhone keeps its own reminder and display preferences.

For the two-phone test, use two iPhones on the same build with different iCloud accounts. On the first phone open Settings → Share feeding history → Invite Partner. Enable iCloud sync if prompted. Enter the second account’s email or phone number, tap Invite Partner, review the permissions and confirm Invite Partner. Apple resolves the recipient. Use the iOS share sheet to send the private link directly to the second phone. If dismissed, tap Send invitation. Open the iCloud link on the second phone, review the sender and access, choose Keep separate or Merge copies for any completed local feeds, then tap Accept invitation. Copies can remain with the owner when the partner leaves.

Start Left in the first phone's main tracker. Once the other phone receives the timer, tap Stop there. Compare both histories. Background updates can be delayed. Open the app or choose Sync now to refresh. Under Manage sharing, the owner can choose Remove partner and confirm Stop Sharing. The participant can choose Leave sharing. Pausing sync alone retains access. Settings → Privacy and data management explains storage and sharing.

## References

[Apple TestFlight overview](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) · [Test information](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/) · [External groups, review and invitations](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/) · [Tester information visible to the developer](https://developer.apple.com/help/app-store-connect/reference/testflight/testflight-tester-information/) · [Milk Tap privacy decision](Privacy.md)
