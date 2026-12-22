# Exporting and recovering Milk Tap history

Milk Tap saves feeds immediately on the iPhone. Its protected local tracker file is excluded from device backups. Before replacing your phone or deleting Milk Tap, make a separate export and check that you can open it.

## Make a protected copy

1. Finish the current feed if you want it in the file. Export includes completed feeds in the visible history, with their original identifiers, sides, switches and times.
2. In **Settings → iCloud and data → Export Feeding History**, enter and confirm a unique passphrase of at least 12 characters. Keep the passphrase separately. Milk Tap has no way to recover it.
3. Tap **Encrypt and choose location**. Choose **On My iPhone** or a secure local drive in Files. Keep health information out of iCloud Drive. Anyone with both the file and passphrase can read its contents.
4. Keep an independent copy on protected local storage outside the phone before replacing it. A file kept only on the original phone can be lost with that phone. Get your partner’s permission before exporting shared history.

Exports exclude the running timer, settings, pending changes as a queue, deleted records, conflict alternatives, Apple Account details and sharing permissions. An unsynchronised completed feed visible in the log is included. Remove unwanted copies separately in Files, including Recently Deleted where appropriate.

## Check or import a copy

1. Transfer the encrypted JSON file to secure local storage accessible from the destination iPhone.
2. Open **Settings → iCloud and data → Import Feeding History**. Choose the file, enter its passphrase and tap **Review history**.
3. Check the date range and counts. Cancel here to test the file without changing history. To restore, confirm the addition. If the history is linked to a shared collection, this also authorises imported feeds to sync and become visible to your partner.
4. Check the final count, recent feeds and next reminder. Reminder preferences, widget privacy and Live Activities are set separately on each phone.

Import adds new records. It preserves existing edits and timers, skips known identifiers including deletion markers, and skips identical segment sequences. A conflicting duplicate identifier within the file, invalid segment or future completion rejects the import. Check your clock and the original file before retrying. If someone changes the history while you review it, reopen the file to refresh the preview.

An old export cannot restore a feed over its deletion marker in the current history. A fresh, independent history has no such markers. An export from before deletion can still contain the deleted feed.

## Sync and sharing

Consumer builds keep feeds local. Only the separately configured development build can test iCloud and sharing, using fictional records in a separate store. The two builds reject each other’s exports. Keep all real records out of the development test store.

For a replacement **test** phone, sign into the same Apple Account, use the same development container and enable sync to retrieve eligible records. To join another person’s shared history, use their private invitation. A deletion can propagate to all connected phones. Sync gives access to the current collection and provides no independent historical backup.

## File format and checks

The app hands the system file picker encrypted bytes only. Version 1 is a JSON envelope with numeric `version`, Boolean `lab`, and Base64-encoded `salt` and `sealed` values. Each export gets a random 16-byte salt. The app derives a 256-bit key from the NFC-normalised UTF-8 passphrase using CommonCrypto PBKDF2-HMAC-SHA256 with 600,000 iterations. CryptoKit AES-GCM seals the payload with a fresh nonce. The combined representation stores nonce, ciphertext and authentication tag. Additional authenticated data is the UTF-8 string `MilkTap.FeedingHistory.v1.personal` or `MilkTap.FeedingHistory.v1.lab` for the corresponding environment.

The decrypted version 1 JSON payload contains `format` equal to `MilkTap`, `version` equal to 1, and an array named `feeds`. Each record has a UUID and ordered segments. Each segment stores its side and absolute start and end in fractional seconds from 1 January 2001 UTC. The app limits the payload to 8 MiB and input files to 12 MiB. It revalidates the entire history before committing additions in a single local transaction.

Run `cd ios && swift test --filter ArchiveTests` for the portable payload and import checks. Run `ProtectedHistoryTests` in Xcode to check the protected envelope, file access, wrong passphrases, tampering and test environment separation. Verify Files destination selection, cancellation, recovery on another iPhone and reminder updates with fictional data on device.
