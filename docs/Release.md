# From checkout to internal TestFlight

The checked-in workflow is manual and offline. It does not create Apple resources or submit an app for review. The signed CloudKit lab has its own [development-only setup](CloudKit.md). Leave that configuration out of Codemagic.

## Existing app identity

| Target | Bundle ID | Required offline capability |
| --- | --- | --- |
| MilkTap | `com.spectatore.MilkTap` | App Groups |
| MilkTapWidget | `com.spectatore.MilkTap.Widget` | App Groups |

Use the existing Apple team and **group.com.spectatore.MilkTap** on both identifiers. This preserves the installed app, widget and history. The host plist enables Live Activities. The extension provides the widgets and iOS 18 controls. Offline alerts use local notification permission. No online login or remote notification capability is required for the offline build.

## Xcode and local checks

1. Use a Mac with Xcode, its command-line tools, and an installed iOS 17 or later iPhone Simulator. CI uses Xcode 26.3 on macOS 15. Use a supported SDK for the intended submission date.
2. Clone the repository and open the project.

```sh
git clone https://github.com/9AB3/Milk-Tap.git
cd Milk-Tap
git switch feature/milk-tap-ios
open ios/MilkTap.xcodeproj
```

3. For local signing, copy `ios/Config/Local.xcconfig.example` to `ios/Config/Local.xcconfig` and replace the team placeholder. Leave the four commented lab lines off for normal use. Keep personal settings, certificates, keys and profiles outside version control. Verify both targets use the intended team and group. Select **MilkTap**, an iPhone destination and **Run**. The app and widget target iPhone on iOS 17 or later.
4. Run these checks from the repository root. The Simulator tests isolate their data from the group. An unsigned simulator alone cannot validate signed group access.

```sh
swift test --package-path ios
python3 -m unittest discover -s ios/scripts -v
scripts/test-ios.sh
xcodebuild -project ios/MilkTap.xcodeproj -scheme MilkTap -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

5. For a local signed distribution archive select a generic iOS device, set an unused build number for **both** targets, select Release and **Product → Archive** with distribution profiles. In Organizer, locate the signed archive. Run `python3 ios/scripts/verify_archive.py /path/to/MilkTap.xcarchive` before distribution. This checks both signatures, the team, group, targets, versions, widget point, privacy files, Live Activities and offline boundary. A development-signed archive with debugging enabled will fail this distribution check by design.

## Apple Developer and Codemagic

1. In [Apple Developer → Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list), confirm both explicit App IDs, the shared App Group and the existing Apple Distribution certificate. Verify both **App Store Connect** provisioning profiles include the same group, team and valid certificate. Recreate only missing, expired or invalid profiles after any capability changes. Do not remove existing App IDs or revoke certificates used by other releases.
2. In [App Store Connect](https://appstoreconnect.apple.com/apps), select the existing Milk Tap app record with the host bundle ID. The extension is embedded in this app. Confirm the most recent uploaded build number for the selected marketing version.
3. In [Codemagic](https://codemagic.io/apps), use the existing repository integration and `codemagic.yaml`. Under team integrations verify the App Store Connect integration named **Codemagic** can upload this app. Under **Team settings → Code signing identities** confirm the certificate including its private key and both distribution profiles. Restrict signing access to trusted maintainers. Do not place credentials in the repository.
4. **The maintainer starts this build manually.** Select the reviewed `feature/milk-tap-ios` revision and **Milk Tap | Internal TestFlight (offline)**. Check the next project build number exceeds the latest upload. The workflow requires the manual trigger source, rejects PR builds, uses `PROJECT_BUILD_NUMBER` for both targets, checks profiles and the signed archive, exports one internal-only IPA and uploads through the configured integration. It does not request external beta or App Store review.
5. When Apple finishes processing, open **App Store Connect → Milk Tap → TestFlight**. Answer encryption and other compliance questions based on the shipped binary. This version uses Apple's CommonCrypto and CryptoKit for passphrase-protected exports. Evaluate the applicable export rules before declaring an exemption. Add the build to the intended internal group if needed.
6. On a dedicated test iPhone with the current beta, tap **Update** in TestFlight. Keep the installed app and widget. Complete the [upgrade](Upgrade.md) and [device checks](Verification.md). TestFlight updates are a manual release step. No signed archive, upload or Apple approval follows from GitHub CI.

## Public release gates

- Verify a signed in-place upgrade, alerts, restart, privacy, accessibility, widget authentication and Live Activity lifecycle on hardware. Test encrypted transfer using fictional data and secure local destinations.
- Publish privacy and support URLs, supply the policy URL through `MILK_TAP_PRIVACY_URL` using the escaped syntax in the example configuration, and verify the in-app link. Check App Privacy responses, required-reason declarations, encryption compliance, age rating, review notes, screenshots and current SDK requirements.
- Real iCloud use remains blocked by [the privacy decision](Privacy.md). Only a separately reviewed release can enable it. Follow [CloudKit setup](CloudKit.md), then verify signed two-phone behaviour, permissions and production configuration before making claims about sharing.
- The internal-only IPA is unsuitable for public review. Prepare a separate distribution candidate, validate in Organizer, and obtain explicit release approval before submission.
