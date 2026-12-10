# Only Us (iOS)

A private, offline, encrypted personal media app for iPhone (iOS 16+), written in SwiftUI.

## Getting the app

Every push to `main` builds an **unsigned** `OnlyUs.ipa` on GitHub Actions and attaches it to a
release under **Releases**. Sideload it with Sideloadly, AltStore, SideStore or a similar tool; the
tool signs it with your Apple ID.

**Keep using the same Apple ID / certificate for updates.** The library's encryption key is kept in
the iOS Keychain, and the Keychain is tied to the signing identity. If an update is signed with a
different identity, the app can't read the key. It then shows an error and leaves your library alone
(nothing is ever erased automatically). Signing again with the original identity restores access.

## Privacy model

- Imports copy only the items you pick. Originals are never modified or deleted.
- Media, thumbnails, covers, profile images and the library database are encrypted with
  AES-256-GCM (CryptoKit) in 1 MiB chunks. The key lives in the Keychain (this device only, not
  in backups). The vault folder is excluded from backups.
- Videos are decrypted in memory, range by range, through an `AVAssetResourceLoader`. No decrypted
  file is written.
- Optional App Lock: a 4–12 digit PIN (PBKDF2-SHA256) plus optional Face ID / Touch ID.
- The app covers itself in the app switcher and while the screen is recorded or mirrored.
  iOS doesn't allow apps to block screenshots.
- There's no network code, no analytics and no AI.

## Building locally

```
brew install xcodegen
xcodegen generate
open OnlyUs.xcodeproj
```
