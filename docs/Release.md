# From checkout to TestFlight

## Internal TestFlight with Codemagic

To test tracking and reminders without a Mac, use the manual [Codemagic workflow](../codemagic.yaml). The build runs offline with account backup disabled. No Render service or Apple sign-in server key is needed. For a local Xcode build, skip to [Run locally on a Mac](#1-run-locally-on-a-mac).

### One-time setup

1. In [Apple Developer](https://developer.apple.com/account/resources/identifiers/list), use the same team as your distribution certificate. Register or verify these identifiers. Enable **Sign in with Apple** as a primary App ID for the app, even for the offline build. Assign the shared group to both targets.

   | Target | Explicit bundle ID | App Group |
   | --- | --- | --- |
   | Milk Tap | `com.spectatore.MilkTap` | `group.com.spectatore.MilkTap` |
   | Lock Screen widget | `com.spectatore.MilkTap.Widget` | `group.com.spectatore.MilkTap` |

2. In [App Store Connect](https://appstoreconnect.apple.com/apps), create or select **one** iOS app record for Milk Tap using the app bundle ID. The widget ships inside it.
3. Under [Profiles](https://developer.apple.com/account/resources/profiles/list), create two **App Store Connect** distribution profiles after enabling the capabilities. Select the app ID for one and the widget ID for the other. Use the Apple Distribution certificate already available in your Codemagic team if valid.
4. In [Codemagic](https://codemagic.io/apps), connect `9AB3/Milk-Tap` to that team and use the repository's `codemagic.yaml`. Confirm the Apple Developer Portal integration called `Codemagic` has permission to upload to Milk Tap. Under **Team settings → Code signing identities → iOS provisioning profiles**, fetch or upload both profiles. Check both have a matching certificate with its private key in Codemagic. Keep credentials out of the repository and restrict signing access to trusted maintainers.

### Run the internal beta

- Start a new build manually. Select the reviewed `feature/milk-tap-ios` branch before merge or `main` after merge. Select **Milk Tap | Internal TestFlight (offline)**. Confirm the revision before starting. Avoid pull request and fork builds with signing access.
- The workflow uses `PROJECT_BUILD_NUMBER` for both targets. If another uploader has used the same version, set the Codemagic project's next build number above the latest upload. The workflow checks both profiles, the archive's signatures, the shared group and the offline settings before exporting the IPA.
- After Apple processes the upload, open **App Store Connect → Milk Tap → TestFlight**. Complete any compliance questions, create or select an **Internal Testing** group, add yourself and assign the build if needed. Install through TestFlight and follow the [physical device checks](Verification.md). Use fictional records and remember that deleting the offline app removes its local history.
- The IPA is restricted to internal testers. The [publishing settings](https://docs.codemagic.io/yaml-publishing/app-store-connect/) upload the build without submitting it for external beta review or App Store review. For an account-enabled release follow sections 3–5 below and upload a separate build.

## 1. Run locally on a Mac

Install a current release of Xcode with an iOS simulator. The project uses Xcode 16 synchronized groups and targets iPhones running iOS 17 or later. Use the SDK currently required by App Store Connect for distribution.

```sh
git clone https://github.com/9AB3/Milk-Tap.git
cd Milk-Tap
git switch feature/milk-tap-ios
open ios/MilkTap.xcodeproj
```

Use the feature branch until the pull request is merged. Select the **MilkTap** scheme and an iPhone simulator. Run the app, then use Product → Test. The extension is embedded in the app. No code generation or third-party iOS packages are needed.

To exercise the same checks as CI, run these from the repository root.

```sh
swift test --package-path ios
scripts/test-ios.sh
xcodebuild -project ios/MilkTap.xcodeproj -scheme MilkTap \
  -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

To choose a particular simulator, pass its UDID as `SIMULATOR_ID` to the script. UI tests use temporary simulator files and bypass the real Keychain, notifications and cloud. They deliberately skip physical devices. Test actual notification and widget behavior separately on hardware. The Swift package also runs on Linux.

## 2. Sign both targets

These steps require the app owner's Apple Developer team. Confirm that the organization owns the identifiers before using them. Replace the suggested values if unavailable.

1. In Certificates, Identifiers & Profiles, register the explicit app ID `com.spectatore.MilkTap` and extension ID `com.spectatore.MilkTap.Widget`. Register the App Group `group.com.spectatore.MilkTap` and attach it to **both** identifiers.
2. Enable **Sign in with Apple** for the app as a primary App ID. Enable **App Groups** in both targets. The extension does not need Apple sign-in or access to session tokens. Local alerts require notification permission at runtime. No APNs key is needed.
3. Copy `ios/Config/Local.xcconfig.example` to the ignored `ios/Config/Local.xcconfig`. Set `DEVELOPMENT_TEAM`, `MILK_TAP_BUNDLE_ID` and `MILK_TAP_APP_GROUP`. The extension ID derives from the app ID. Keep automatic signing enabled. Leave the API address empty while testing offline.
4. Connect a development iPhone, enable Developer Mode as required, select it as the run destination and run **MilkTap**. A shared container error is a reason to check the profiles, entitlements and group names. Do not delete the app to troubleshoot an unsynced history.
5. Open Milk Tap once. Hold the Lock Screen, authenticate, choose **Customize → Lock Screen**, tap the area below the clock, add the rectangular **Milk Tap** widget and tap **Done**. Widgets belong to a specific Lock Screen. Only the user can add or remove one. Apple may require unlocking on every interaction.
6. Complete the offline and reminder checks in [Verification](Verification.md) before enabling real accounts.

## 3. Prepare the backup service

The Render Blueprint in [render.yaml](../render.yaml) targets **Spectatore → Milk Tap → Production**. A plan has been prepared with automatic sync and automatic deploys disabled. It proposes a Virginia web service with 0.5 CPU and 512 MB memory, plus a private PostgreSQL 16 database with 0.1 CPU, 256 MB memory and 15 GB storage. Both are paid. Obtain approval for the region, recurring price, storage and backup policy before applying. At the [listed rates](https://render.com/pricing) the proposed resources total approximately $17.50 per month, including $7 for the service, $6 for database compute and $4.50 for 15 GB of storage. Confirm the quote, workspace charges and usage fees in the dashboard. Render's [free database](https://render.com/docs/free) expires after 30 days and has no backups.

1. Read [backend/README.md](../backend/README.md) and run the PostgreSQL tests against a disposable database. Choose a release commit with passing CI. In Render, use the existing Milk Tap Blueprint. Review the connected branch and re-plan against the release revision. After merge, point it at the intended release branch before deleting the feature branch. Check the diff lists only the intended database and web service in the existing project. Stop if the target or proposed changes differ.
2. In the Apple Developer portal, create a **Sign in with Apple** key linked to the primary app ID. Secure the one-time download in a secret manager. Record the key ID and team ID. Never send private keys in chat or put them in the app, source control or CI logs.
3. Store the five manual environment values directly in Render when applying the approved plan. Use the native bundle ID for `APPLE_CLIENT_ID`, plus `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` and a newly generated `TOKEN_ENCRYPTION_KEY`. The [backend guide](../backend/README.md) describes key generation and recovery. The database injects `DATABASE_URL` automatically. Keep a separate, protected backup of the encryption key. Losing it makes stored records unrecoverable.
4. Confirm external database access is blocked. Render's private address uses TLS with a self-signed certificate, so the app explicitly requires SSL. Review private-network isolation, retained logs, data location, backup retention, restoration and access controls before handling real records. The web service enforces credential setup at startup. It migrates through Alembic in a pre-deploy step.
5. Check the deployed service's HTTPS `/healthz` endpoint for HTTP 200 and `{"status":"ok"}`. Check that an unauthenticated empty sync request returns 401. The health check alone cannot verify Apple credentials. Exercise sign-in, recovery on a second phone and deletion with a dedicated test identity.
6. Keep the prior service revision available. On regression, pause rollout and redeploy a known compatible revision. Confirm database compatibility before rolling back application code. Restore into an isolated database with the matching encryption key and verify a test record before considering a database cutover. A restore can also recover deleted records or revoked sessions. Reconcile those before reopening traffic.

## 4. Configure the release build

Set the actual API origin in the ignored xcconfig. Leave off `/v1`. The empty build-setting expansion prevents xcconfig from interpreting a pair of slashes as a comment. The example domains below are intentionally invalid.

```xcconfig
MILK_TAP_API_BASE_URL = https:/$()/api.example.invalid
MILK_TAP_PRIVACY_URL = https:/$()/example.invalid/privacy
MARKETING_VERSION = 1.0.0
CURRENT_PROJECT_VERSION = 1
```

Publish an accurate privacy policy and support contact first. Describe who operates the service, the purpose and location of processing, retention and deletion schedules, account recovery, logs, subprocessors and how to make a privacy request. Review the in-app notice in Settings and both privacy manifests against the final service. Complete App Privacy in App Store Connect, including synced health data and the linked user ID for app functionality. Review export compliance, age rating, account deletion and applicable health-data obligations with the operator. Milk Tap records user choices and schedules reminders. It gives no feeding or medical advice.

## 5. Archive and distribute

1. Create the iOS record **Milk Tap** in App Store Connect with the same bundle ID. Set a unique build number for each upload. Confirm the app and widget versions match and that Release resolves the expected server.
2. In Xcode choose **Any iOS Device (arm64) → Product → Archive**. In Organizer, locate the resulting archive in Finder. From the repository root, verify the signed bundles, entitlements, privacy manifests and server address. Replace both example arguments.

   ```sh
   python3 ios/scripts/verify_archive.py /path/to/MilkTap.xcarchive \
     --expected-api-url https://api.example.invalid
   ```

3. Use **Validate App**, then **Distribute App → App Store Connect → Upload**. Resolve any signing, SDK or entitlement errors before distribution. The verification script supplements Apple's validation.
4. In App Store Connect → TestFlight, wait for processing, complete compliance questions, add internal testers and install the build through TestFlight. For external testers, supply beta review information, contact details, testing instructions and submit for Beta App Review.
5. Run [Verification](Verification.md) again on the TestFlight build. Keep test data fictional. Add real-device screenshots, support and policy URLs, review notes explaining the optional account, widget setup and unlock behavior, and any additional metadata Apple requires. Confirm deletion and recovery against the final service before submitting for App Review. Do not submit a build with a blank API URL as the account-enabled release.
