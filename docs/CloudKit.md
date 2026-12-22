# Production CloudKit for the partner exercise

**The reported Development schema is sufficient.** The case-sensitive field names and types below match [CloudKitZone.swift](../ios/App/Cloud/CloudKitZone.swift). No additional app fields, record types, indexes, public database permissions or containers are needed. Production deployment still requires an authorised person to inspect the live diff. Neither GitHub CI nor Codemagic deploys it.

## Manual schema deployment

1. Open [CloudKit Console](https://icloud.developer.apple.com/), choose **Spectatore Pty Ltd** and open **CloudKit Database**. Check the team and select **iCloud.com.spectatore.MilkTap**.
2. Select **Development**. Open **Schema → Record Types** and compare the two app-defined types with this table. Leave Apple system fields and the system share record alone.

| Record type | Record name chosen by Milk Tap | Field | Type and meaning |
| --- | --- | --- | --- |
| `MilkTapSession` | Session UUID string | `payload` | Bytes, JSON-encoded `SyncRecord` |
| `MilkTapHead` | `current` | `transactionID` | String, a new UUID for each committed batch |
| `MilkTapHead` | `current` | `activeID` | String, the active session UUID. Absent when idle |

3. Open **Deploy Schema Changes** from the schema controls for **Development**. Check the source, Production destination and every difference before confirming. Expect only the missing definitions above, plus any Apple-managed metadata. No data migration or public read/write grants are intended. Stop on unexpected changes, extra app fields, wrong types or permission changes. Check the container and team again. No reset, deletion or record editing is necessary.
4. If the changes match and are approved, choose **Deploy** and wait for completion. If there is no diff, check Production directly. This promotes the schema. Development records, accounts, zones, subscriptions and invitations do not transfer. Treat Production schema changes as permanent. See [Apple's deployment guide](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema).
5. Switch to **Production** in the same container. Reopen **Schema → Record Types** and verify each field above. If a field is missing, resolve it in Development and re-review the diff. TestFlight uses Production even for internal testers.
6. After [the signed build](Release.md) is installed, enable test sync on phone A. Create a generated example, sync and privately invite phone B. Accept on B, sync and run [checks A–F](Verification.md). Verify receipt and a reverse change on both phones. No one should pre-create zones, records, subscriptions or a share in Console.
7. Where Apple permits inspection for the current test account, check the Production **private** zone on A and **shared** zone on B. Look for `MilkTapSamplesV1`, a `current` head, the generated record and the system zone share. The host registers a content-available database subscription in the applicable scope, `family-private-v1` on A and `family-shared-v1` on B. Verify registration in the account's subscription view where available. The app shows a background-update warning on registration failure and retries on the next exchange. Test unsolicited receipt with the other phone backgrounded. Manual refresh verifies exchange only. Console team membership does not give access to arbitrary users' private data.

The exercise uses a new zone **name** inside the registered container. A zone is created per owner by the app. It uses the existing schema. The generated recipe lives inside `payload`. A private zone-wide `CKShare` uses Apple's reserved share record name and public permission `.none`. The share admits one private read/write participant. No public database, query indexes, server credentials or APNs provider are involved.

## Build and storage boundaries

| Path | Selection | Local file | Cloud access |
| --- | --- | --- | --- |
| Personal history | Normal Debug or Release, ordinary controls | `tracker.json` | None |
| Partner exercise | Release, `MILKTAP_PRODUCTION_CLOUD`, plist `productionSamples` | `sharing-samples-v1.json` | Production, `MilkTapSamplesV1`, generated records after consent |
| Local development lab | Debug plus `MILKTAP_CLOUD_LAB`, plist `developmentLab` | `fictional-lab.json` | Development, `MilkTapFamilyV1`, fictional tests only |
| Automated UI exercise | Debug Simulator with test UUID | Two temporary files | None |

[Base.xcconfig](../ios/Config/Base.xcconfig) sets the same container on both targets. Only the host signs for CloudKit, Production APNs and the registered container. The host plist enables `CKSharingSupported`, Live Activities and remote notification background delivery. The extension signs for the App Group only. [CloudConfiguration](../ios/App/Cloud/CloudConfiguration.swift) checks the compiled selection, plist mode, identifiers and flags. A mismatch disables transport. The personal store never qualifies, including when test sync is active.

The production store checks its filename, snapshot type, binding and generated records on load, mutation and exchange. Each row must reproduce the scripted timeline, including its reserved ID namespace, mutation lineage, side changes, timestamps and deletion state. Renaming a file or adding a flag cannot convert a normal feed. There is no free-form sample editor or import route. A system timestamp drives the active animation and is removed on completion. The script always starts at 02:00 on a virtual day, advances ten minutes per switch and adds fifteen on Stop. The idle clock shows at least two hours after the start. Compare the scripted values separately from actual delivery delays.

For engineering only, the three optional Debug settings in [Local.xcconfig.example](../ios/Config/Local.xcconfig.example) select the lab together. Its fixtures can use manually entered times, so use fictional data exclusively in an isolated development environment. Never distribute that build. Release rejects mixed compilation flags. A separate offline Release can be checked by clearing `MILK_TAP_RELEASE_FLAGS` and setting `MILK_TAP_RELEASE_PLIST` and `MILK_TAP_RELEASE_ENTITLEMENTS` to the respective `Config/App/Offline-Info.plist` and `Config/App/Offline.entitlements` paths. This diagnostic option has no distribution workflow.

## Invitations and recovery

- Follow [the phone instructions](TestFlight.md). An Apple Account email or phone number resolves one participant via Apple. Messages, AirDrop or another system share destination delivers the private URL. A forwarded URL alone grants no access.
- The application and scene delegates receive cold and running invitations. Pasting an iCloud HTTPS URL requests metadata. The app holds the invitation for review, verifies container, zone, system share ID, owner, private role, read/write permission and status, then accepts a pending invitation after consent. An already accepted invitation reuses the authorised zone. For an expired or revoked link, ask the owner to cancel or remove and issue a fresh invitation. Check the iCloud account if the link is refused.
- Joining sets aside the participant's earlier sample history. Finish an active local sample first. Personal timers continue independently. A connected owner must finish an existing sharing arrangement before joining someone else. An owner reconnecting with local samples to an existing share must separately approve including them. A changed share tag invalidates that approval.
- **Sync Now** retries. Pausing **iCloud sync** retains the connection and pending changes. Membership and account checks continue on refresh. Ending access requires online confirmation. **Remove Partner** removes the share, leaving the owner's private zone intact. **Leave Sharing** ends the participant's access. The participant recovers their own sample history on detection.
- Confirmed account changes or participant access loss detach the shared view. Unsent participant edits and unresolved drafts are isolated locally for an authorised rejoin with the same account and zone. Old owner data cannot silently follow a new account. Detection can be delayed offline, and iOS may retain old snapshots. The app cannot recall screenshots.
- On a replacement phone, the owner enables test sync under the original account. A participant uses **Join Partner → Reconnect to an accepted share**. When multiple matching zones exist, use the specific invitation instead. A missing bound private zone needs explicit recreation. An empty change page never wipes the local file. Unsent changes on a lost or erased phone cannot be fetched. For personal records use [protected transfer](Backup.md).

## Exchange and delivery limits

The host saves each action under the local file lock before requesting exchange. A durable outbox coalesces events per session. The UUID, original start, segments, current side and boundary, revision, mutation ID, generation, bounded ancestry, modification time and state support cross-device continuation. Completed segments preserve the end time. Account identifiers, contact details and local preferences are outside the session payload.

Each zone-change page and its server change token commit together. Token expiry triggers replay. Conditional, atomic writes include the zone head and changed sessions. Merging the head's active record serialises competing starts. Collisions cause a fresh pull. The earliest start and then UUID choose one active timer. A concurrent timer can be held for review. A delayed earlier stop can release a non-overlapping timer. Completion wins against a competing switch. Deletion markers prevent stale edits from returning. Explicit restore creates a new generation. Review offers recovery, keeping both overlapping feeds or explicit removal. Acknowledgements clear only submitted mutations.

Local actions, App Intents, foregrounding, network recovery, silent database changes and **Sync Now** trigger work. Registration failure leaves manual exchange available. Quota and network failures keep unsent changes. The coordinator coalesces requests and bounds retries. The timer ticks locally. No polling loop runs. The phone asks iOS to refresh the corresponding widget and reconcile existing activities. A remote start needs a local action to show a new Live Activity. Sample reminders recalculate as a preview and never schedule personal alerts.

The displayed sync time describes the last completed local exchange. Background delivery and widget reloads may be delayed by iOS, network conditions, force-quit, Background App Refresh settings or Low Power Mode. Refresh both phones before diagnosing missing updates. No fixed delivery time is promised.
