# Existing installations and migration

## Audit before the changes

The starting branch was `068c281`, including the manual internal TestFlight workflow and XML signature check. The baseline run passed 19 Swift package tests, 34 former service and integration tests, and three local archive tests. The macOS signature round trip required Xcode tools. These figures describe the baseline and the retired tests are excluded from current results.

The v1 store used a locked, atomically replaced App Group JSON file. A running feed kept its own UUID, segment revision and current start alongside completed segments. Completed sessions kept UUIDs, mutations and deletion markers. The previous optional online implementation used a custom identity, credentials and per-record exchange. It did not share the running timer. Neither it nor its infrastructure is required by this version.

The original rectangular widget and its authenticated intent worked from a local snapshot. The app used an asynchronous foreground task and a three-minute refresh loop. It could draw the prior timer or empty in-memory state before rereading after a widget action. Undo could survive an unrelated mutation indefinitely. Several views measured from completion even when reminders counted from the start.

The update retains the project, identifiers, app group, history editor, colour system, App Group lock and notification request design. The host reads local storage before first presenting the dashboard, rereads at foreground entry and activation, and handles app-process intent commits directly. Buttons compare the displayed revision under lock. Background views hide the dashboard. A failure to read the file disables ordinary editing until retry. Foreground and remote reconciliation schedule the local reminder, refresh extension snapshots and reconcile any activity. iOS controls cached snapshots and timeline delivery.

## Upgrade contract

- Use the same Apple team, bundle IDs, group and file name. The offline app and widget continue using `group.com.spectatore.MilkTap/tracker.json`. Existing compact widgets retain kind `MilkTapTracker`.
- The first reader, including a widget, locks the separate lock file. A missing file means a fresh install. An existing file must decode and validate. Unknown versions, unreadable files and invalid data fail closed. Never fix a failed upgrade by deleting the app or file.
- A v1 read copies UUIDs, segment sides, precise dates, active revision, mutation IDs, deletion markers, reminder switch, interval, anchor and widget choice. It drops obsolete transport credentials and cursors from the state model and never assumes consent. All eligible records are available for a future explicitly authorised initial sync. The application no longer reads or writes legacy credentials.
- An old false widget flag can mean the original default or a deliberate opt-out. Details stay hidden until a one-time choice. Existing true remains enabled. A new standalone installation enables the last feed and chooses the start for reminders. Joining another history asks separately.
- After validating the full migrated state, write a protected sibling staging file, exclude it from device backup, sync it, then atomically rename it over the old file under the lock. The file remains available after first unlock. Subsequent reads use version 2. A write failure leaves the original intact.
- Allow an installed TestFlight build to upgrade **in place**. Do not uninstall first. Version 1 cannot read a v2 file. Roll forward with a fixed v2 reader if needed. Do not downgrade a device with migrated history. Export a protected copy using the new build once you have verified its history.

## Upgrade test

On a dedicated phone with only fictional data, install the preceding offline beta, record completed feeds, set a non-default reminder and widget preference, start and switch an active feed, then upgrade without removing the compact widget. First exercise the widget while locked, then reopen the app. Compare IDs and exact times in a development fixture, verify the timer, settings, history and privacy choice, stop once and check the next alert. Repeat with an empty log, a hidden widget and a device restart. Check the first unlock case explicitly. See [Verification](Verification.md).
