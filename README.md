# Milk Tap for iPhone

Milk Tap tracks breastfeeding on iOS 17 and later. Tap Left or Right, switch sides as needed, then stop to save a single feed. The timer, history, edits, reminders and personal widgets work offline. Elapsed time always counts from the first start.

[**Feeding Trends**](docs/FeedingTrends.md) counts sessions by start time. Both counts appear in the timer card. Tap either for monthly totals, daily averages and editable entries. Set **Feeding preferences** to start each day at any minute, with 6 am as the default. The Home Screen widgets also show frequency.

**Optional partner sharing** lets two people use the same feeding history with separate Apple Accounts. Either can start, switch, stop, edit or delete a feed. Enabling sync uploads real history to iCloud. A joining partner can keep their earlier log separate or explicitly merge copies. Each phone controls its own reminders and widget privacy. Leave sync off to track locally.

Apple approval is unverified. Review [the privacy and compliance considerations](docs/Privacy.md), particularly Guideline 5.1.3(ii), before using real data or distributing the build.

## Start here

1. Check the [CloudKit setup](docs/CloudKit.md) in the existing container. Phase 3 requires one additional record type for shared day settings. Read the manual migration note before testing preference sync.
2. Follow the [signing and release guide](docs/Release.md) to refresh the host profile in Codemagic if needed and run **Milk Tap | TestFlight** on `feature/milk-tap-ios`.
3. Use [the external TestFlight guide and draft review notes](docs/TestFlight.md) to request beta review and invite the partner. Update the existing installation in place.
4. On the iPhones, open **Settings → Share feeding history → Invite Partner**. The TestFlight email installs the app. A separate private iCloud invitation connects the ordinary trackers. Run [checks A–F](docs/Verification.md) with fictional entries first. For a rejected invitation, follow the [CloudKit troubleshooting steps](docs/SharingTroubleshooting.md) before changing anything in Console.

Neither parent needs a development device, local Mac or Milk Tap account. The [original brief](Milk-Tap-Brief.md) is historical. The current app uses Apple services directly for optional sync and sharing. It has no separate login or backend.

## Engineering

- [Core](ios/Core) owns the timestamped segments, local transactions, existing file migration, record validation, persistent outbox and conflict handling. [Upgrade notes](docs/Upgrade.md) describe the storage boundaries.
- [Shared](ios/Shared) and [Widget](ios/Widget) handle authenticated actions, widget timelines and activities. The host and extension use the same App Group. See [Lock Screen, Live Activity and Control Centre setup](docs/Surfaces.md).
- [App](ios/App) provides the timer, history, [protected Files transfer](docs/Backup.md), preferences and sharing review. The [host CloudKit code](ios/App/Cloud) handles private invitations, account changes, push updates and zone exchange. The extension has no iCloud or push entitlement.

Run from the repository root with a Swift toolchain and Python 3.

```sh
swift test --package-path ios
swift test --package-path ios -c release
python3 -m unittest discover -s ios/scripts -v
```

For optional development, open [the Xcode project](ios/MilkTap.xcodeproj) and select **MilkTap** with an iPhone Simulator. Normal Debug is offline. Run `scripts/test-ios.sh` for hosted tests and UI tests. GitHub Actions also compiles an unsigned generic iPhone Release and the isolated lab. CI uses fictional fixtures and temporary stores, without signing credentials or live Apple Accounts. Signed distribution and physical-device testing are separate checks.
