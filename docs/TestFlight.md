# External TestFlight and partner testing

Two separate invitations are involved. **TestFlight email** gives someone access to install Milk Tap. **The private iCloud invitation inside Milk Tap** connects one partner to a generated sample history. Neither invitation grants access to the ordinary feeding log.

## Prepare the build for beta review

1. Follow [Release](Release.md) to start **Milk Tap | TestFlight** on `feature/milk-tap-ios` in Codemagic. Confirm the App Store Connect upload succeeded. Verify the [Production schema](CloudKit.md) before requesting review.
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

## Connect two iPhones in Milk Tap

1. **Owner** — Open the gear icon → **Settings → Partner Sharing**. Confirm **Generated samples only**. Expand **Invite Partner**, tap **Enable test sync**, review what will go to iCloud and confirm. Wait for sync. If an existing share is reported, review the partner and the sample history before proceeding.
2. **Owner** — Enter the other parent's Apple Account email or phone number. Tap **Create private invitation**, check the intended account and permissions, then confirm **Invite Partner**. Both people can read, edit and delete shared examples. When **Invitation pending** appears, use **Send private invitation** and send the iCloud link privately via Messages, AirDrop or another available share destination.
3. **Partner** — Open the private link on the invited iPhone. Alternatively expand **Settings → Partner Sharing → Join Partner**, paste the link under **iCloud invitation link** and tap **Review invitation**. Finish any local *sample* timer first. A personal timer can continue. Review the owner and shared access, then tap **Accept invitation**. Prior local samples are set aside while connected. Personal records are never merged.
4. **Both phones** — Verify **Connected to** the expected partner, or the generic partner label if Apple supplies no name. Open **Settings → Partner Sharing → Open sample tracker**. Use the controls inside the sample tracker for all handovers. The ordinary home screen and standard widgets continue to record only on that iPhone.
5. Try [the two-phone acceptance checks A–F](Verification.md). Look for changes on the other phone before continuing. iOS can defer remote notifications and widget refreshes. Use **Sync Now** if needed and record the delay. **Up to date on this iPhone** describes a local exchange. It cannot confirm the other device has received the change.

If delivery fails, use **Manage Sharing → Resend Invitation** while pending. For the wrong recipient, choose **Cancel Invitation** and create a new one for the correct account. A returning participant can use **Join Partner → Reconnect to an accepted share**. Check the invited Apple Account, connectivity and available iCloud storage first. An expired or revoked link requires a new invitation.

To end access, the owner selects **Manage Sharing → Remove Partner** or the participant selects **Manage Sharing → Leave Sharing**. Confirm and refresh both phones. The owner keeps the sample history. The participant returns to their own samples once the change is detected. Turning off **iCloud sync** pauses exchange without revoking access.

## Draft TestFlight information

### Beta App Description

Milk Tap is a one-handed breastfeeding tracker for iPhone. Start on either side, switch sides and save a feed. Review and correct entries, use Lock Screen widgets and choose local reminders. The ordinary feeding log stays on your iPhone and works offline.

This beta includes a separate partner exercise with generated fictional feeds. Two iPhones with different Apple Accounts can try a timer handover using a private iCloud invitation. Personal feeding history cannot be shared. Please use only the generated examples for partner testing.

### What to Test

Open Settings → Partner Sharing → Open sample tracker. Try Left, Switch and Stop. The simulated feed starts at 02:00. One switch adds ten minutes and stopping adds fifteen. Expect one 25-minute sample with ten minutes left and fifteen right. No need to wait 25 minutes.

For a handover, connect using Invite Partner and the separate private iCloud link. Start Left in the sample tracker on one phone. Once it appears on the other phone, switch there, then stop on the first. Compare both histories. Try a brief offline period, reconnect and check for duplicates. Try Sync Now if an update is delayed.

Optional checks include Allow sample widget and the Milk Tap — Sample Lock Screen widget. The sample reminder is a preview only. Confirm the ordinary history, widgets and reminders are unchanged. Report device models, iOS versions, build number, steps and approximate delays. Please omit personal history, private links, account details and identifying screenshots from feedback.

### TestFlight App Review notes

Milk Tap has no developer-operated account system, separate sign-in or custom server. The ordinary timer and history work without iCloud. For a single-device demonstration, open Settings → Partner Sharing → Open sample tracker and tap Left, Switch, Stop. The simulated clock shows 04:00 after this sequence, two hours from the first start. Turn on Preview a reminder and choose three hours. The preview shows 05:00 from the start or 05:25 from the end. The preview schedules no notification.

For the optional network test, use two iPhones on the same build with different iCloud accounts. On the first phone open Settings → Partner Sharing → Invite Partner → Enable test sync and confirm. Enter the second phone's Apple Account email or phone, choose Create private invitation, confirm Invite Partner and use Send private invitation. Open the resulting iCloud link on the second phone, review the access disclosure and choose Accept invitation. Both phones can then use Open sample tracker. Start on one, switch on the other and stop after the update arrives. Sync Now requests a refresh. Under Manage Sharing the owner can remove the partner. The partner can also leave.

The release uses Apple's production CloudKit private and shared databases for generated samples, one named participant and no public access. Apple resolves the recipient's account. Sample actions include a system-generated start time for the current exercise step so the timer can tick on both devices. Both people can change or delete examples. The owner keeps the sample history after sharing ends. CloudKit background notifications can be delayed. A separate sample widget requires permission on each phone.

Personal feeding history, real timers and imported records are excluded from this exchange. The restriction remains in place pending clarification of App Review Guideline 5.1.3(ii). The app does not use HealthKit. The exercise offers no personal history import, manual date entry or real feeding alerts. Settings → Privacy and data management explains local storage, sharing and deletion.

## References

[Apple TestFlight overview](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/) · [Test information](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/) · [External groups, review and invitations](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/) · [Tester information visible to the developer](https://developer.apple.com/help/app-store-connect/reference/testflight/testflight-tester-information/) · [Milk Tap privacy decision](Privacy.md)
