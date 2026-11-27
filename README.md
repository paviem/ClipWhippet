<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="ClipWhippet icon">
</p>

<h1 align="center">ClipWhippet</h1>

<p align="center">
  A lightweight macOS menu bar clipboard manager with on-device OCR.<br>
  <a href="https://github.com/paviem/ClipWhippet/releases/latest"><b>Download</b></a> ·
  <a href="https://paviem.github.io/ClipWhippet/">Website</a> ·
  <a href="SPEC.md">Spec</a>
</p>

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/panel.png" alt="The clipboard panel with pinned and recent items">
      <p><b>Everything you've copied, one shortcut away.</b> ⌥⌘V opens your history. Pin what you reuse and paste with ↩ or ⌘1–9.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/search.png" alt="Searching for whippet finds text inside two images and an email">
      <p><b>Search finds text inside images.</b> Copied screenshots are read on your Mac in the background, so their words are searchable.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/images/welcome.png" alt="The welcome window listing the shortcuts and permissions">
      <p><b>Grab text and tables from the screen.</b> ⌥⌘O copies text from any area, QR codes included. ⌥⌘T copies a table that pastes into Numbers or Excel.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/images/settings.png" alt="Settings with shortcuts, updates and permissions">
      <p><b>Private and up to date.</b> Nothing leaves your Mac. Password managers are excluded, and updates arrive automatically.</p>
    </td>
  </tr>
</table>

**Status:** M1–M4 are built: history, quick panel, search, pins and paste; screen text, QR code and
table capture; auto-OCR, drop to OCR and privacy settings; app icon, welcome window, Sparkle updates
and a release script. Public releases wait on a Developer ID certificate for notarization.

## Requirements
- macOS 26 or later
- Swift 6.2+ (Xcode or the Command Line Tools)

## Build and run
```bash
scripts/build-app.sh          # release build → build/ClipWhippet.app
scripts/build-app.sh debug    # debug build
open build/ClipWhippet.app
```
Set `BUNDLE_ID`, `VERSION`, `BUILD` or `SIGN_IDENTITY` in the environment to override the defaults.
`SIGN_IDENTITY` can also go in `scripts/local.env` (not committed), e.g. `SIGN_IDENTITY="(TEAMID)"`.
Without it the app is signed ad hoc, and macOS forgets its Screen Recording and Accessibility
permissions after every rebuild.

## Test
```bash
swift test
```

## Release
```bash
scripts/release.sh 0.2.0 --notes notes.md            # build, sign, make the DMG, update docs/appcast.xml
scripts/release.sh 0.2.0 --notes notes.md --publish  # also create the GitHub release and push the feed
```
- The build number is the git commit count, so every release is newer than the last.
- Updates are signed with the Sparkle EdDSA key in the login keychain (account `ClipWhippet`).
  **Back it up**: without it, existing users can't receive updates.
  `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account ClipWhippet -x key.txt` exports it.
- For builds other Macs will open, set `SIGN_IDENTITY` to a "Developer ID Application" certificate
  and `NOTARY_PROFILE` to a notarytool profile (`xcrun notarytool store-credentials`). The script
  then notarizes and staples the DMG. With any other identity it warns and skips notarization.
- The update feed is `docs/appcast.xml`, served by GitHub Pages at
  https://paviem.github.io/ClipWhippet/appcast.xml. DMGs are attached to GitHub Releases.
- `swift scripts/make-icon.swift` redraws `App/AppIcon.icns`.

## Using it
- **⌥⌘V** opens the panel: type to search, ↑/↓ to move, ↩ to paste, ⇧↩ for plain text,
  ⌘1–9 to pick, ⌘P to pin, ⌘⌫ to delete, ⇥ to change filter, Esc to close.
- **⌥⌘O** captures text from an area of the screen (hold ⇧ while dragging for a table);
  **⌥⌘T** captures a table. QR codes and barcodes in the area are saved too.
  Captured text opens in an editor first: fix anything that was misread, then press **⌘↩** to copy
  (Esc cancels). Turn this off in Settings → Text Recognition to copy straight away.
  Needs **Screen Recording** access.
- Text in copied images is read in the background, so screenshots are searchable.
- Drop images or PDFs on the menu bar icon or the panel (or use **Read Text from File…**)
  to copy their text.
- Right-click an item in the panel for Paste as Plain Text, Pin, Delete, and for tables,
  Copy as Markdown Table or Copy as CSV.
- The menu bar icon lists recent items and has Capture, Pause, Clear History, Settings and
  Check for Updates. Settings → General turns automatic update checks on or off.
- Pasting into other apps needs **Accessibility** access (System Settings → Privacy & Security).
  Without it, the item is copied and you press ⌘V yourself.
  Ad-hoc signed builds get a new signature on every build, so macOS may ask for access again.

## Layout
```
Sources/ClipWhippetCore   storage (GRDB + FTS5), pasteboard parsing, privacy rules
Sources/ClipWhippet       menu bar app: monitor, panel, paste, settings
Tests/ClipWhippetCoreTests
App/Info.plist            bundle template used by scripts/build-app.sh
App/AppIcon.icns          app icon (drawn by scripts/make-icon.swift)
scripts/release.sh        DMG, notarization, appcast, GitHub release
docs/                     GitHub Pages: landing page and Sparkle appcast
```
History lives in `~/Library/Application Support/ClipWhippet/`.

## License
MIT. See [LICENSE](LICENSE). Bundles GRDB.swift, KeyboardShortcuts and Sparkle, which are also MIT-licensed.
