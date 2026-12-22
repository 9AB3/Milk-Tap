# Exporting and recovering Milk Tap history

**Personal feeds stay on this iPhone.** Milk Tap saves them immediately in a protected local file that is excluded from device backups. TestFlight partner sharing syncs generated examples only. Signing in to the same Apple Account on another phone cannot recover your personal history. Before replacing your phone or deleting Milk Tap, make a separate export and check that you can open it.

## Make a protected copy

1. Finish the current feed if you want it in the file. Export becomes available when you have at least one completed personal feed. It includes all completed feeds in your personal history, with their original identifiers, sides, switches and times.
2. In **Settings → iCloud and data → Export Feeding History**, enter and confirm a unique passphrase of at least 12 characters. Keep the passphrase separately. Milk Tap has no way to recover it.
3. Tap **Encrypt and choose location**. Choose **On My iPhone** or a secure local drive in Files. Keep health information out of iCloud Drive. Anyone with both the file and passphrase can read its contents.
4. Keep an independent copy on protected local storage outside the phone before replacing it. A file kept only on the original phone can be lost with that phone.

Exports exclude the running timer, deleted feeds, settings, sample tracker, pending sync queue, conflict alternatives, Apple Account details and sharing permissions. Remove unwanted copies separately in Files, including Recently Deleted where appropriate.

## Check or import a copy

1. Transfer the encrypted JSON file to secure local storage accessible from the destination iPhone.
2. Open **Settings → iCloud and data → Import Feeding History**. Choose the file, enter its passphrase and tap **Review history**.
3. Check the date range and counts. Tap **Cancel** to test the file without changing history. To restore, tap **Import new feeds**. If every record is already known, there is nothing to add.
4. Check the final count, recent feeds and next reminder. Choose reminder preferences, widget privacy and Live Activities separately on the destination phone. An import never authorises personal sharing.

Import adds new records. It preserves existing edits and timers, skips known identifiers including deletion markers, and skips identical segment sequences. A conflicting duplicate identifier within the file, invalid segment or future completion rejects the import. Check your clock and the original file before retrying. If someone changes the history while you review it, reopen the file to refresh the preview.

An old export cannot restore a feed over its deletion marker in the current history. A fresh, independent history has no such markers. An export from before deletion can still contain the deleted feed.

## Upgrades and sample sharing

Update Milk Tap in place. The TestFlight build keeps the existing personal file (`tracker.json`) and accepts previous version 1 personal exports. You do not need to reinstall or import a copy just to upgrade.

The [partner exercise](CloudKit.md) uses a separate file (`sharing-samples-v1.json`) and CloudKit zone (`MilkTapSamplesV1`). It has no import or export option. The tracker rejects importing feeds into that history, and personal archives reject generated sample identifiers. Connecting, leaving or changing a sample history leaves personal exports and imported feeds local. Sync propagates sample edits and deletions. It provides no independent recovery copy.

Developers using the optional Debug lab must keep real records out of `fictional-lab.json`. Its fictional exports and personal exports are incompatible. Only in that lab can imported fictional feeds sync to an authorised partner. Get permission before exporting a shared lab history.

## File format and checks

The app hands the system file picker encrypted bytes only. Version 1 is a JSON envelope with numeric `version`, Boolean `lab`, and Base64-encoded `salt` and `sealed` values. Each export gets a random 16-byte salt. The app derives a 256-bit key from the NFC-normalised UTF-8 passphrase using CommonCrypto PBKDF2-HMAC-SHA256 with 600,000 iterations. CryptoKit AES-GCM seals the payload with a fresh nonce. The combined representation stores nonce, ciphertext and authentication tag. Additional authenticated data is the UTF-8 string `MilkTap.FeedingHistory.v1.personal` or `MilkTap.FeedingHistory.v1.lab` for the corresponding environment.

The decrypted version 1 JSON payload contains `format` equal to `MilkTap`, `version` equal to 1, and an array named `feeds`. Each record has a UUID and ordered segments. Each segment stores its side and absolute start and end in fractional seconds from 1 January 2001 UTC. The app limits the payload to 8 MiB and input files to 12 MiB. It revalidates the entire history before committing additions in a single local transaction.

From `ios`, run `swift test --filter ArchiveTests` for payload and import checks and `swift test --filter SampleTests` for sample isolation. Run `ProtectedHistoryTests` in Xcode to check the protected envelope, file access, wrong passphrases, tampering and test environment separation. On an iPhone, use fictional entries to verify Files destination selection, cancellation, recovery on another iPhone and reminder updates. With sample sharing connected, confirm the export preview counts only completed personal feeds and the imported entries never appear in the sample tracker.
