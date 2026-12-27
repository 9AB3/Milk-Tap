# Milk Tap release guide

Use the existing manual Codemagic workflow to upload a new **Release** build to App Store Connect. Then follow [External TestFlight and reviewer notes](TestFlight.md) to arrange beta review, invite a tester and connect two iPhones.

**This release can sync real feeding records after consent.** On a fresh install or an upgrade from the local or sample-only build, feeding continues locally until the user enables iCloud sync or accepts a private invitation. The app uses the `MilkTapPersonalV1` zone for the owner's history. Earlier sample consent, records and invitations do not carry over. Each iPhone keeps its own reminder and Lock Screen settings.

The publisher is responsible for assessing [Apple's privacy rules](Privacy.md), including whether storing manually entered breastfeeding records in iCloud is permitted. This implementation has no independently verified Apple approval. Assess that risk before distribution, including beta testing. The TestFlight process requires no local Mac, device registration, Developer Mode, development profile, direct IPA installation or Codemagic plan change.

## Check the existing setup

Use the **Spectatore Pty Ltd** Apple Developer organisation, its existing Milk Tap app record and the current Apple Distribution signing identity. Both targets must retain `group.com.spectatore.MilkTap` so an in-place update can read the installed history and widget settings.

| Target | Bundle ID | App Store profile permissions |
| --- | --- | --- |
| MilkTap | `com.spectatore.MilkTap` | App Groups, CloudKit with `iCloud.com.spectatore.MilkTap`, production push notifications |
| MilkTapWidget | `com.spectatore.MilkTap.Widget` | App Groups. The host handles CloudKit and remote notifications. |

1. In [Codemagic](https://codemagic.io/apps), open the existing Milk Tap application connected to `9AB3/Milk-Tap`. Check the App Store Connect integration named **Codemagic** has App Manager access and can upload to the existing app record.
2. Under **Code signing identities**, confirm the Apple Distribution certificate has its corresponding private key and matches both unexpired App Store profiles. The host profile has been regenerated in Apple Developer. **Fetch or upload that regenerated profile to Codemagic if its stored copy predates the capability changes.** Check for stale matches. Keep the existing widget profile if still valid. Codemagic matches both bundle identifiers from the app's prefix.
3. If a check fails, compare the two profiles to the identifiers and capabilities in [Apple Developer](https://developer.apple.com/account/resources/identifiers/list). Correct the affected profile and refresh its copy in Codemagic. Preserve the App IDs, group, container and working certificates. Avoid revoking a key used by another release.
4. In [App Store Connect](https://appstoreconnect.apple.com/apps), open **Apps → Milk Tap → TestFlight**. Check the next project build number exceeds the most recent upload for this marketing version. Review existing groups' automatic distribution settings before building if you want all assignments to be manual.
5. Follow the [CloudKit schema checks](CloudKit.md). Verify the Production types and fields. If pending, manually review and deploy only the intended schema before testing sync or requesting beta review. Phase 3 adds the MilkTapFeedingDay record type with one payload field of type Bytes to the existing schema. The app creates the record after consent. The manual schema step is required for shared reporting preferences. The build can run independently of schema deployment. Signing checks cannot confirm whether production has the record types.
6. Review the [privacy disclosures and App Privacy answers](Privacy.md). Before requesting review, supply a working public HTTPS privacy policy with support contact details. Set `MILK_TAP_PRIVACY_URL` in the reviewed Release configuration using the escaping shown in [Local.xcconfig.example](../ios/Config/Local.xcconfig.example). An ignored local file never reaches Codemagic. If the setting is empty, the in-app privacy notice remains available and the external link is hidden. Verify the link on the actual candidate.

## Run a reviewed build

1. In Codemagic select **Start new build**, choose branch **feature/milk-tap-ios** and workflow **Milk Tap | TestFlight** (`ios-testflight`). Review the selected commit and its [codemagic.yaml](../codemagic.yaml). Only an authorised maintainer should press **Start new build**.
2. Check the printed Git revision and the build number. The workflow accepts the manual/API source, allows the reviewed feature branch or main, and rejects pull requests, tags, webhook starts and schedules. Select the feature branch for this release. Protect both branches, restrict signing and API access to trusted maintainers, and never start a signed build from unreviewed YAML. [Codemagic reports both UI and API starts as `api`](https://docs.codemagic.io/yaml-basic-configuration/environment-variables/).
3. Watch the profile setup, Release settings check, signed archive and final IPA checks. Confirm the single artifact is `build/testflight/MilkTap.ipa`. Check **Publishing** for a successful App Store Connect upload. If verification fails, fix the cause and rerun manually. Keep verification enabled.
4. Wait for Apple to process the upload. Match the version and build under **TestFlight → Builds → iOS** and check processing or compliance messages. A successful upload alone does not establish beta approval. Use [the TestFlight guide](TestFlight.md) for the next steps.

The workflow uses [App Store signing](https://docs.codemagic.io/yaml-code-signing/signing-ios/) with `distribution_type: app_store`, the existing integration and `PROJECT_BUILD_NUMBER` on both targets. It exports locally with the Production iCloud environment and leaves Xcode version management disabled. It omits the internal-only export restriction. [Codemagic publishing](https://docs.codemagic.io/yaml-publishing/app-store-connect/) authenticates and uploads the IPA. Both `submit_to_testflight` and `submit_to_app_store` are false, and no beta groups are assigned. Beta review, tester invitations and public App Store submission remain manual.

## What verification covers

- The preflight reads Xcode's resolved Release settings for both targets. It checks the app and widget identifiers, team, version, build, App Group, container, production compilation flag and absence of Debug or development lab flags. The generated export options must name both App Store profiles and permit external testing.
- [The verifier](../ios/scripts/verify_archive.py) checks the signed archive **and** unpacks the exported IPA for a second check after export signing. It verifies both signatures, certificate trust, Apple Distribution identity, profile dates and authorised certificates. It checks the team ID from the selected signing files against the Spectatore Pty Ltd profiles, signatures and certificate subject. No example team ID is trusted.
- It checks the embedded WidgetKit extension, iPhone and version metadata, privacy manifests, group and actual signed entitlements. The production host must declare `productionPersonal`, Live Activities, sharing support, remote notification mode, the expected CloudKit container and service, Production environment and production APNs. The widget must have no cloud or push entitlements. Debugging, unresolved build variables, obsolete API configuration and internal-only export flags fail verification.

## Optional engineering checks

These commands run from the repository root. The Swift package and portable verifier fixtures use fictional data. Apple's signing round trip needs macOS. The generic iPhone build and Simulator suite need Xcode and an installed iPhone Simulator. GitHub CI runs unsigned checks separately from distribution.

```sh
swift test --package-path ios
python3 -m unittest discover -s ios/scripts -v
xcodebuild -project ios/MilkTap.xcodeproj -scheme MilkTap -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
scripts/test-ios.sh
```

To repeat the artifact checks on the signing machine, use the workflow's generated export options and project build number.

```sh
python3 ios/scripts/verify_archive.py build/MilkTap.xcarchive --mode production \
  --export-options export_options.plist --build "$PROJECT_BUILD_NUMBER"
python3 ios/scripts/verify_archive.py build/testflight/MilkTap.ipa --mode production \
  --export-options export_options.plist --build "$PROJECT_BUILD_NUMBER"
```

For a separately prepared signed offline configuration, use `python3 ios/scripts/verify_archive.py /path/to/MilkTap.xcarchive --mode offline`. This path expects the current `Offline-Info.plist` marker, `Offline.entitlements`, no production or lab flag, Live Activities and valid distribution signing. It rejects cloud, push and sharing claims. This preserves a diagnostic path without adding another Codemagic workflow. Keep the optional Debug development lab out of distribution.

Never commit credentials, profiles, signing keys, exported logs, production data or invitation links. Restrict build-log and artifact access. Keep signing material out of the unsigned GitHub workflow.

## Before any public release

Verify the [in-place upgrade](Upgrade.md), [device checks](Verification.md), accessibility, notifications and [encrypted backup recovery](Backup.md). Review the supported SDK, screenshots, age rating, privacy policy, contact URLs, encryption compliance, required-reason APIs and App Store metadata for the actual candidate. Review [the privacy assessment](Privacy.md) against the actual handling of feeding data in private and shared iCloud databases. Confirm consent, withdrawal, retention and recovery on both phones. TestFlight distribution never guarantees App Store acceptance. Public App Store submission requires separate authorisation.
