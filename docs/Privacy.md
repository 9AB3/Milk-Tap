# Privacy and distribution decision

**Personal feeding history cannot be uploaded or shared.** The TestFlight build can use Production CloudKit for generated examples only. Tracking, edits, reminders and widgets work locally without signing in. No Milk Tap login, tracking, advertising, third-party analytics, HealthKit integration or external application server is used.

## Apple policy review

[Guideline 2.2](https://developer.apple.com/app-store/review/guidelines/#beta-testing) says TestFlight submissions should be intended for public distribution and comply with the App Review Guidelines. Significant updates should go through TestFlight App Review. External beta approval and public App Store approval are separate decisions. TestFlight is the channel for evaluating this exercise. Reassess any test-specific UI before a public release.

[Guideline 5.1.3(ii)](https://developer.apple.com/app-store/review/guidelines/#health-and-health-research) says apps “may not store personal health information in iCloud.” Breastfeeding times, side, duration and frequency could reveal a parent's lactation or an infant's feeding patterns. Manual input, no HealthKit, an encrypted file, omitting names, a private database, an invitation and informed consent do not establish an exemption. A working share or an approved sample beta would not settle eligibility.

## What happens to your data

| Where | Information and controls |
| --- | --- |
| This iPhone | Personal sessions, active timer, edits and local preferences live in a protected App Group file shared with the extension. The file is excluded from device backups. After first unlock it can be read while locked for widget use. People with device access can see local history. Review [Lock Screen privacy](Surfaces.md) and notification settings. |
| Your Files | [Encrypted exports](Backup.md) contain completed personal feeds. You choose the passphrase and destination. Choose **On My iPhone** or secure local storage and keep health information out of iCloud Drive. The app cannot recover a passphrase or revoke any copies. Imported personal records stay local. |
| Local practice | The separate sample tracker starts empty. It generates records from fixed example times, with no custom dates, personal editor or import. Use it only as a rehearsal, never to track real feeds. Opening the exercise does not authorise uploads. |
| Optional test sync | Apple stores the owner's generated history in a private iCloud zone after consent. Records include example sides, simulated boundaries, IDs, revision information and deletion markers. While active or held for review, an example includes a system-generated step timestamp for the running display. The completed or discarded record drops that reference. Service metadata such as actual account, modification and invitation activity may still identify people and test times. |
| Partner invitation | Apple resolves one Apple Account email or phone number. Milk Tap does not retain the typed address in its history. Apple processes participant identity, access and invitation data. A name may appear if available. The chosen sharing destination handles the link. Keep it private. |
| Partner's phone | A consenting partner can read, edit and delete earlier and future shared examples and continue an active test timer. Their own practice history is set aside. Their personal history is separate. The sample widget and activity require separate local permission. Sample reminders are previews. Each phone controls its actual alerts. |
| Background delivery | Apple handles database change notifications without app-supplied feed details. The host fetches authorised changes and checks the account again. No timer ticks are uploaded. App-specific account and zone bindings, change tokens and unsent updates are kept locally. |

## Access, retention and deletion

Edit or delete a personal feed from History. Local undo is brief. A version marker prevents a removed feed from returning through stale updates or imports. Sample deletion synchronises and retains the generated recipe for explicit restore. An unsent change remains on its originating phone until it can sync or is set aside. Avoid uninstalling to fix a sync problem.

Pausing **iCloud sync** retains membership. The owner can cancel a pending invitation or remove the partner. A participant can leave. Detection of removal restores the participant's own examples, hides shared records and requests refreshed surfaces. Unsent changes and review drafts are held separately for an authorised rejoin under the same account and zone. The owner retains the shared samples. Access checks can be delayed offline. Screenshots, sent links and old system snapshots cannot be recalled. An account change never authorises migration to another account.

Removing the app and all users of the App Group can erase local data, including unsent work. It does not clear Apple’s copy or independently exported files. Manage copies in Files separately. The owner can review app storage in iPhone Settings under their Apple Account → iCloud → Manage Storage where available. Deleting the app's iCloud data may affect every device and partner. Ending access and deleting stored data are different actions. Do not delete a zone or reset a container as a test procedure.

## App Store Connect privacy worksheet

Review the [App Privacy definitions](https://developer.apple.com/app-store/app-privacy-details/) for the actual release, the support process and any added SDKs. Apple defines collection in terms of transmission allowing the developer or its third-party partners access beyond servicing the request in real time. App functionality alone is not an exemption.

- The personal tracker processes data locally. Do not describe health information as uploaded. The generated exercise is fictional. Apple and the invited participant process real account and activity information. Do not describe the beta as entirely offline or anonymous.
- Both privacy manifests currently declare no tracking and no collected data types. The basis for this candidate is that Milk Tap has no developer endpoint, analytics or third-party SDK accessing that data, and uses private and shared user databases. Account lookup occurs through Apple's API. The developer receives no payload copy through the app. Confirm this interpretation for the actual distribution, diagnostics, CloudKit access and feedback arrangements before publishing answers.
- If developer or partner access qualifies as collection, assess **Contact Info** (email, phone or name), **Identifiers** (user ID), **User Content** (shared content) and **Usage Data** (test actions). For any retained account-linked data, disclose the applicable linked types and purposes such as **App Functionality**. Reconcile the label, manifests and policy before distribution. Do not mark data as used for tracking absent actual tracking. Review Xcode's privacy report for required-reason APIs.
- Publish a reviewed HTTPS privacy policy and support contact, set `MILK_TAP_PRIVACY_URL` in the Release configuration and supply the URL to Apple. Verify **Settings → Privacy and data management** on the final build. The in-app text is available without that link. No public URL or contact was assumed. Check encryption export compliance independently. Never put real histories, Apple credentials, private links or identifying screenshots in issue reports.

## Before any personal sharing

1. Ask [Apple App Review support](https://developer.apple.com/contact/app-store/) for a documented determination covering manually entered breastfeeding logs, in-progress timers, sides, durations and deletions, both private backup and a shared CloudKit zone, and a single invited caregiver. Include the data flows, widgets, account switching, consent, revocation and export behaviour. If unresolved or prohibited, keep personal iCloud use disabled.
2. If Apple explicitly permits the intended use, review legal, privacy and retention duties. Design a separate eligible personal store binding and zone. Reuse the existing coordinator, conditional exchange and offline outbox. Do not repurpose the sample zone, relabel data, remove sample validation or make registration imply consent.
3. Add separately reviewed owner and participant choices showing the recipient, earlier history scope, future records, active timer, edits, deletions, disconnection, retention and recovery. Default to keeping unrelated histories separate. Require informed opt-in for each scope, account and any existing-history transfer. Recheck the current share and identity before committing.
4. Connect only eligible mutations to the relevant personal widgets, Live Activities and local reminder reconciliation. Verify in-place upgrades, opt-out, protected local transfer, account change, revocation, pending work, deletion, actual alerts and recovery on signed phones. Update disclosures and submit the changed build for review. There is no runtime switch that enables personal uploads in this release.

The optional Debug lab uses a different file and Development zone. Its manual entries must be fictional. It cannot substitute for a Production test. See [CloudKit](CloudKit.md) for configuration and failure behaviour.
