# Milk Tap 1.0 · App Store release review

24 December 2026 · iPhone · [Candidate code](https://github.com/9AB3/Milk-Tap/commit/613e89d2124e6f8a12a744d184b3a8c0dc10636b) · [Latest Xcode checks](https://github.com/9AB3/Milk-Tap/actions/runs/51473378668)

**Hold submission** until the final UI run, iCloud use, public links, declarations and signed two-phone checks below are resolved. This document contains draft wording for publisher review. It is unsuitable as a public privacy or support URL.

## What changed

- Pause freezes the current side and total. Resume continues on that side. Resume before switching sides. Stop during a break saves the feed at the moment the pause began.
- Use Pause in the app, Live Activity or medium and large Home Screen widgets. Small and Lock Screen widgets keep two controls and offer Resume while paused.
- The original start determines daily and monthly counts, the rolling 24 hours, time since last feed and start-based reminders. The editor shows excluded breaks and rejects changes that split or lose a break.
- **Update both phones before using Pause.** Older builds can stop syncing if they encounter break data. This protects against silently turning a break into feeding time. Normal records retain their previous wire format. Sessions with pause data use a versioned envelope in the existing MilkTapSession payload. No new CloudKit fields or record types are needed for Pause. Exports with breaks require a current reader.

## Evidence and limits

- 83 portable Swift tests passed in both Debug and Release. Coverage includes simulated partner handoff, disk relaunch, reminders, duplicate actions, archive round trips and a 6 am rollover across a month boundary.
- A separate deterministic test compared 1,000 synthetic sessions and 18,422 timing actions against a reference timer. The start, end, last side and active totals matched.
- The production app and widget compiled without signing. All 120 app and 18 archive verification tests passed on the Mac runner before the final button layout change. The archive checks use fixtures. Earlier UI runs exposed intermittent failures to tap controls. The latest code places controls in a dedicated row outside scrolling history. **Require a passing run on that revision** and test the signed candidate on devices.
- The iPhone target supports iOS 17 and later. The production app requests CloudKit, production push and the App Group. The widget requests the same App Group only. Sharing and Live Activities are enabled. The icon is an opaque RGB 1024 × 1024 PNG. Both privacy manifests, four entitlement files and four property lists parsed successfully.
- Local storage uses iOS file protection and is excluded from device backups. Sync starts off for a new installation. Sharing checks the container, zone, private participant and read/write permission. No advertising SDK, direct Render path or analytics integration was evident in the reviewed targets.
- The signed distribution IPA, live Production schema, App Store Connect declarations, delivery between two accounts and Apple's determination remain unverified.

## Release gates

1. **Clarify iCloud eligibility.** [Guideline 5.1.3(ii)](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research) prohibits personal health information in iCloud. Whether these breastfeeding records fall within that category needs clarification. Consent and private sharing alone do not settle it. [Guideline 2.2](https://developer.apple.com/app-store/review/guidelines/#beta-testing) covers TestFlight too. If Apple considers the records covered, revise storage before distribution and plan migration without losing existing histories.
2. **Supply working links.** Publish a reviewed privacy policy and a support page with a public contact. The current privacy setting is empty. Set `MILK_TAP_PRIVACY_URL` in [tracked release configuration](../ios/Config/Base.xcconfig) using the escaping in [the example](../ios/Config/Local.xcconfig.example). Verify Settings → Privacy and data management and enter both URLs in App Store Connect. Test both signed out. See [Apple’s review checklist](https://developer.apple.com/app-store/review/).
3. **Confirm disclosures.** Generate the Xcode privacy report. Check actual access to retained data, including support submissions, against [Apple’s App Privacy definitions](https://developer.apple.com/app-store/app-privacy-details/). Both manifests declare no tracking, collection or required-reason APIs. Confirm those answers against the signed candidate. Review [export compliance](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption) for protected exports using CryptoKit and CommonCrypto. Complete the age rating, availability, rights, screenshots with fictional records and review contact.
4. **Build the existing app.** When eligible, run [Milk Tap | TestFlight](Release.md) manually in Codemagic on `feature/milk-tap-ios`. Verify the reviewed commit, increasing build number, Production iCloud, both signatures and signed IPA. Confirm the [Production schema](CloudKit.md) and tester group settings. The workflow uploads to App Store Connect. Review and public submission remain manual.

### Question for [Apple App Review](https://developer.apple.com/contact/app-store/)

Milk Tap is a manual breastfeeding timer for caregivers. It records start and finish times, breast side, breaks, active timers and edits. Counts and graphs are calculated on the phone. With explicit consent, the app can sync the log and feeding-day settings to a private CloudKit database and share it with one invited Apple Account with read/write access. The app does not use HealthKit. Would this specific use of iCloud for private sync and partner sharing fall under the restriction in guideline 5.1.3(ii)?

## Signed two-phone check

Use separate Apple Accounts and the same build. Use fictional histories for destructive checks. Keep existing personal histories intact.

- [ ] Upgrade both phones in place. Confirm history, feeding-day preference and partner connection survive. On a clean installation verify local timing works before iCloud consent.
- [ ] Start right on A. Once synced, pause on B after about 60 seconds. Leave paused for 30 seconds. Verify the same frozen total on both phones and visible widgets. Close and reopen A during the pause.
- [ ] Resume on A for 30 seconds, switch to left for another 30 seconds, then stop on B. Expect one feed of about 2 minutes, 90 seconds right and 30 seconds left, with 2½ minutes since the start. Allow for tap timing.
- [ ] Start on B, pause on A, then stop while paused. End time should equal the pause. Check both reminder anchors. No extra feed or reminder should appear during the break.
- [ ] Cross the 6 am boundary. Confirm the feed belongs to its original day. Change the day start and check both phones and the monthly graph. The rolling count should be unaffected.
- [ ] Try a stale widget action after a partner update. Make offline edits and reconnect. Check for duplicates, silent loss and unresolved versions.
- [ ] Test VoiceOver, larger text, dark mode, Lock Screen, widgets and Live Activity. Check all bottom buttons before and after relaunch. Hide shared details on one phone and confirm details clear after refresh.
- [ ] Export and reimport a fictional feed with a break. Check duration, editing, duplicate prevention and wrong-passphrase handling. Revoke access on a disposable share and verify removal after reconnection.

## Draft privacy policy

**Publisher review required.** Add the effective date, public contact, actual handling and retention terms for support requests and regional disclosures. Verify the protections provided by service providers. Revise wording if the iCloud scope changes.

### Milk Tap privacy policy

Spectatore Pty Ltd provides Milk Tap to help caregivers time feeds and review their history. You can record feeds without creating a Milk Tap account. Milk Tap does not use advertising or analytics trackers.

**On your phone.** Milk Tap records feed times, breast sides, switches, pauses, durations and edits. Your iPhone calculates feed counts and trends. The app and widgets share a protected file that is excluded from device backups. It remains accessible after the phone’s first unlock so widgets can work. Losing the phone or removing the app can lose unsynced entries.

**Optional iCloud sync.** If you enable sync, Apple stores past and future feeds, active timers, changes, record identifiers, deletion markers, the reporting time zone and start of your feeding day in iCloud. Devices use these records to apply changes and prevent duplicate entries. Apple processes account and invitation details to identify your chosen partner. Milk Tap does not add the invitation address to your feeding history.

**Sharing.** One invited partner can see, change, export and delete earlier and future shared feeds. Each person can change the feeding-day setting. When joining, you can keep your earlier log separate or add copies of completed feeds. The owner keeps the shared history when sharing ends. Your original log returns when your phone detects that you have left. Unsent changes can remain on the phone for a future authorised rejoin.

**Display and notifications.** Widgets and Live Activities can expose times, sides, counts and trends to people nearby. Review Show last feed and Live Activities on each phone. Remove widgets to prevent their display. Reminders are optional and controlled separately on each phone. Apple delivers sync signals to help devices check for changes.

**Retention and deletion.** Open a feed in History to edit or delete it. Changes sync when enabled. Version markers can remain to prevent deleted feeds returning. Unresolved versions may remain until reviewed. Turn off iCloud sync to pause exchange. Existing cloud copies and partner access remain. In Manage sharing, remove your partner or leave the share to end access. Offline devices may show older copies until they reconnect. Review the owner’s iCloud storage settings to manage remaining cloud data.

**Exports.** Exported files are protected by a passphrase. Keep them in a secure location and delete unwanted copies separately. Milk Tap cannot recover a lost passphrase or recall files, screenshots or messages that have already been shared.

**Contact.** For privacy enquiries, contact Spectatore Pty Ltd at [public support address]. Leave out feeding histories, personal invitations, passwords and Apple Account credentials.

## Draft support page

### Milk Tap support

To take a break, tap Pause. Resume continues on the same side. Stop saves the feed up to the pause. To switch sides after a break, tap Resume and then Switch.

For sharing, update both iPhones first. In Settings, open Share feeding history and invite the other person using their Apple Account. Send the private link from the share sheet. If updates appear delayed, open Milk Tap on both phones and tap Sync now. Check that both phones show the expected connection. Keep the app installed while troubleshooting to protect unsynced entries.

For help, contact Spectatore Pty Ltd at [public support address]. Include the app version, iOS version and steps to reproduce the problem. Leave out feeding data, invitations, account information and passwords.

## Draft store listing

**Milk Tap**

Breastfeeding timer & history

Start a feed with one tap. Switch sides, take a break and pick up where you left off. Milk Tap keeps one timer for the feed and shows how long you spent on each side.

See when the last feed started, compare your feeding day with the past 24 hours, and explore daily counts by month. Choose when your day starts so overnight feeds appear where you expect.

Use widgets and Live Activities for quick updates. Record feeds locally or choose private iCloud sharing with one partner so either of you can continue the same feed.

## Draft App Review notes

No developer login is required. Start a local feed using Left or Right, tap Pause, Resume, Switch and Stop. Tap the saved feed to edit or delete it. Tap View feeding trends to inspect daily counts. Settings contains feeding preferences, device-specific reminders, widget controls and the privacy policy.

Optional sharing needs separate iCloud accounts on two iPhones. On the owner’s phone, enable iCloud sync and use Invite Partner. Send the private link to the invited Apple Account. On the other phone open that link, review the invitation and join. Both users can read and change the shared history, including the active timer. Use fictional test entries. To end access, open Manage sharing. The app does not require a paid plan or HealthKit access.
