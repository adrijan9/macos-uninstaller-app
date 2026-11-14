# Uninstaller

Uninstaller is a SwiftUI app for macOS 13 Ventura and later. Open [Uninstaller.xcodeproj](Uninstaller.xcodeproj), select the **Uninstaller** scheme, and press ⌘R. Choose or drop a third-party app, review the files found, and confirm the selection before moving it to Trash. History can restore individual items to their original locations. Settings controls permanent deletion, advanced cache locations, and safe-item selection.

The scanner checks the current user's Library, selected system Library folders, and application copies found through standard app folders, Launch Services, and Spotlight. It reports unreadable locations and leaves files with uncertain ownership or unavailable sizes unchecked. Full Disk Access lets the scan include additional protected Library folders.

## Tests

```sh
xcodebuild -project Uninstaller.xcodeproj -scheme Uninstaller -destination 'platform=macOS' test
```

The tests create their own app bundles and Library fixtures. The Trash test moves a temporary fixture to the current user's Trash and restores it.

## Administrator files

The embedded launch daemon uses SMAppService and requires both executables to be signed by the same Apple Developer team. Install a signed build in Applications, enable the helper in Uninstaller Settings, and approve it in System Settings. Each batch requires administrator authorization. The helper accepts unchanged root-owned matches inside its allow-list and keeps restorable items in a private administrator Trash. Restore those files from History. System extensions and receipts are informational.

## Disk images

Build a local, ad-hoc-signed disk image with `Scripts/package.sh --local`. The local build supports user-file removal and restore.

For distribution, store a notarytool Keychain profile and run:

```sh
Scripts/package.sh 'Developer ID Application: NAME (TEAMID)' NOTARY_KEYCHAIN_PROFILE
```

The script signs both executables with Hardened Runtime, packages the app, signs the image, submits it to Apple, and staples the ticket. Disk images are written to `build/distribution`. See [Apple’s macOS packaging instructions](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution).
