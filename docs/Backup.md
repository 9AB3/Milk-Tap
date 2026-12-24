# Exporting and recovering Milk Tap history

**Make and check a separate protected copy before replacing a phone or deleting Milk Tap.** The tracker file is excluded from device backups. Optional iCloud sync keeps the current history on connected phones. Edits and deletions travel too. An encrypted export lets you keep an independent copy of completed feeds at a point in time.

Check which history is open before exporting or importing. While connected to a partner, both people can export shared feeds. Get permission before saving someone else’s information. Ending access cannot recall copies already saved outside Milk Tap.

## Make a protected copy

1. Finish the current feed if you want it in the file. For a connected history, check **Settings → Share feeding history**, use **Sync now** and wait for pending changes to clear so recent updates can arrive. You can also export offline. The file includes every completed feed currently visible on this iPhone, with original identifiers, sides, switches and times.
2. In **Settings → iCloud and data → Export Feeding History**, enter and confirm a unique passphrase of at least 12 characters. Keep the passphrase separately. Milk Tap has no way to recover it.
3. Tap **Encrypt and choose location**. Choose **On My iPhone** or a secure local drive in Files. Keep health information out of iCloud Drive. Anyone with both the file and passphrase can read its contents.
4. Keep an independent copy on protected local storage outside the phone before replacing it. A file kept only on the original phone can be lost with that phone.

Exports exclude the running timer, deleted feeds, settings, pending sync queue, conflict alternatives, Apple Account details and sharing permissions. A locally completed feed can be included before it reaches iCloud. A participant’s earlier private history set aside during sharing is excluded. Export that history before joining if you need a copy. Remove unwanted files separately in Files, including Recently Deleted where appropriate.

## Check or import a copy

1. Transfer the encrypted JSON file to secure local storage accessible from the destination iPhone.
2. Open **Settings → iCloud and data → Import Feeding History**. Choose the file, enter its passphrase and tap **Review history**.
3. Review **In file**, **New feeds**, **Skipped** and the date range. Tap **Cancel** to test the file without changing history. If every record is already known, there is nothing to add.
4. With a local-only log, tap **Import new feeds**. With an iCloud connection, use **Import and allow sharing** only if you intend to add those records to the connected history. Paused connections can upload the additions when resumed. A connected partner can read, edit, export and delete them. Copies already sent can remain with the owner if you leave.
5. Check the final count, recent feeds and next reminder. Choose reminder preferences, widget privacy and Live Activities separately on the destination phone. Local-only imports can also be uploaded later if you choose to enable sync or merge copies into a partner’s history.

Import adds new records. It preserves existing edits and timers, skips known identifiers including deletion markers, and skips identical segment sequences. A conflicting duplicate identifier within the file, invalid segment or future completion rejects the import. Check your clock and the original file before retrying. If someone changes the history while you review it, reopen the file to refresh the preview.

An old export cannot restore a feed over its deletion marker in the current history. A fresh, independent history has no such markers. An export from before deletion can still contain the deleted feed.

## Recovering on another phone

For an ordinary [update](Upgrade.md), keep Milk Tap installed. Existing `tracker.json` data and earlier version 1 personal exports remain compatible. There is no need to import a file solely to update the app.

For a replacement phone, keep the previous installation intact until you have checked the recovered history. If a connection exists, check **Changes pending** on the old phone first. An unsent change or local review draft may exist only on that phone. Use the recovery path that matches the history you want.

| Previous history | Recovery |
| --- | --- |
| Local only | Transfer the encrypted copy to the replacement phone and follow the import steps. Leave **iCloud sync** off to keep the imported feeds local. |
| Owner’s iCloud history | Use the original Apple Account, then **Settings → iCloud and data → iCloud sync → Enable sync**. If a partner already has access, check the disclosure before choosing **Sync and share**. Let the download finish before considering an import. |
| Joined partner’s history | Use the invited Apple Account and **Settings → Share feeding history → Join Partner → Reconnect to an accepted share**. Review who has access and choose **Reconnect**. If access ended, ask the owner for a new private invitation. |
| Local history set aside when joining | On the original participant phone this returns after leaving or detected revocation. A replacement phone cannot retrieve that local copy through the partner’s share. Use its separate protected export or the participant’s own previously synchronised private history. |

When joining with records already on the new phone, **Keep separate** leaves them out of the shared history. **Merge copies** adds eligible completed feeds after the shared download finishes. Use the [partner guide](TestFlight.md) to review the consequences before choosing.

If iCloud reports a missing private history, preserve a local export and confirm the account before using **Recreate missing iCloud history → Upload again**. This uploads what the owner still has locally. It cannot recover remote-only records.

Personal archives reject generated sample identifiers. The old sample store and invitations are separate from personal sync. Developers using the optional Debug lab must use fictional entries only. Lab files and personal exports have different authenticated scopes.

## File format and checks

The app hands the system file picker encrypted bytes only. Version 1 is a JSON envelope with numeric `version`, Boolean `lab`, and Base64-encoded `salt` and `sealed` values. Each export gets a random 16-byte salt. The app derives a 256-bit key from the NFC-normalised UTF-8 passphrase using CommonCrypto PBKDF2-HMAC-SHA256 with 600,000 iterations. CryptoKit AES-GCM seals the payload with a fresh nonce. The combined representation stores nonce, ciphertext and authentication tag. Additional authenticated data is the UTF-8 string `MilkTap.FeedingHistory.v1.personal` or `MilkTap.FeedingHistory.v1.lab` for the corresponding environment.

The decrypted version 1 JSON payload contains `format` equal to `MilkTap`, `version` equal to 1, and an array named `feeds`. Each record has a UUID and ordered segments. Each segment stores its side and absolute start and end in fractional seconds from 1 January 2001 UTC. The app limits the payload to 8 MiB and input files to 12 MiB. It revalidates the entire history before committing additions in a single local transaction.

From `ios`, run `swift test --filter ArchiveTests` for payload and import checks, `swift test --filter PersonalSharingTests` for connection and merge behaviour, and `swift test --filter SampleTests` for sample isolation. Run `ProtectedHistoryTests` in Xcode to check the protected envelope, file access, wrong passphrases, tampering and test environment separation. On iPhones containing only fictional test histories, verify Files destination selection, cancellation, recovery, reminder updates, an import while connected and a change of sharing access during review. Confirm that private feeds set aside on the participant’s phone stay out of the shared export.
