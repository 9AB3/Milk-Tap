# Milk Tap

A native SwiftUI feeding tracker for iPhone on iOS 17 and later. The app, interactive Lock Screen widgets, Live Activities and Control Centre use one local history. Start on either side, switch as often as needed, and stop to save one feed. No account or network connection is required.

**This branch keeps TestFlight offline.** The separate CloudKit development configuration accepts fictional testing only. Personal history is ineligible for upload pending clarification of [App Review Guideline 5.1.3(ii)](docs/Privacy.md). The original product brief is historical. This branch supersedes its account and infrastructure requirements.

## Run and test

Open [the Xcode project](ios/MilkTap.xcodeproj) on a Mac. Select **MilkTap** and an iPhone Simulator. Follow [Release](docs/Release.md) to sign a device build, upgrade an existing installation or run the manual internal TestFlight workflow.

```sh
swift test --package-path ios
python3 -m unittest discover -s ios/scripts -v
# On macOS with Xcode and an installed iOS 17+ simulator
scripts/test-ios.sh
```

The portable Swift package contains the same state, storage, timing, migration, import and reconciliation code as the targets. GitHub Actions also builds the unsigned Release app and extension, compiles the fictional configuration and exercises the app and UI in Simulator. No live Apple Account is used in CI.

## Design

- [Core](ios/Core) persists absolute timestamps and contiguous side segments. A switch changes the current segment and revision, preserving the original start. Elapsed time and gaps between feeds use start times. Each iPhone can schedule its own single local reminder from the start or the finish.
- [Shared](ios/Shared) handles authenticated actions, local alerts, activity lifecycle and extension refresh. The App Group file is read under a separate cross-process lock. A widget tap validates the displayed revision inside the same transaction that saves the result.
- [App](ios/App) presents the timer, history, editor, settings, protected Files transfer and conflict review. [Widgets](ios/Widget) include the original compact widget, optional paired panels, Live Activity and Dynamic Island. Four Control Centre actions are available from iOS 18.
- [Cloud](ios/App/Cloud) contains the development-only transport, invitations and access checks. The lab uses a separate file, explicit consent and a private zone-wide share for one partner. See [CloudKit](docs/CloudKit.md) for setup, schema, safety boundaries and delivery limits.

## Guides

[Setup and TestFlight](docs/Release.md) · [Lock Screen and controls](docs/Surfaces.md) · [Export and restore](docs/Backup.md) · [Privacy](docs/Privacy.md) · [Upgrade and architecture](docs/Upgrade.md) · [Verification and two-phone tests](docs/Verification.md)
