# ClipWhippet — v1 Spec

*Draft, 2026-11-27.*

## Summary
A lightweight macOS menu bar app that combines a searchable clipboard history with on-device OCR. Text inside screenshots and copied images becomes searchable and pasteable. Nothing leaves the Mac.

## Goals
- Find anything copied recently, including text inside images, in under 2 seconds.
- Grab text from anywhere on screen with one hotkey.
- Feel native and stay out of the way: no Dock icon, low memory use, almost no CPU when idle.

## Non-goals (v1)
- Sync across devices, translation, AI features, Shortcuts integration.
- A Mac App Store release.
- Any network access, apart from Sparkle update checks.

## Platform
- macOS 26+ (Tahoe), required for `RecognizeDocumentsRequest`. Built and tested on Apple silicon. Intel Macs that run macOS 26 are supported on a best-effort basis.
- Swift 6, SwiftUI with AppKit where needed. Uses the system Liquid Glass look by default.

## Distribution
- Direct download: a Developer ID–signed, notarized DMG, built with the hardened runtime and not sandboxed (pasting into other apps needs that).
- Updates through Sparkle 2 with an EdDSA-signed appcast over HTTPS. Users can turn automatic checks off in Settings.
- Sparkle checks once a day. Because the app has no Dock icon, it uses Sparkle's gentle reminders for scheduled updates. The menu has "Check for Updates…".
- `scripts/release.sh` builds the app, makes a DMG (the app plus an Applications link), signs it, notarizes and staples it when a notary profile is set, signs the update with the EdDSA key, and adds it to `docs/appcast.xml`. With `--publish` it creates the GitHub release, then pushes the appcast, so the feed never lists a DMG that isn't uploaded yet.
- The build number (`CFBundleVersion`) is the git commit count.
- Until a Developer ID certificate is bought, builds are signed with an Apple Development certificate. They run on the developer's Mac, but Gatekeeper blocks them elsewhere, so no public release is made yet.

## Features

### F1. Clipboard history
- Check `NSPasteboard.general.changeCount` every 0.5 s. When it changes, save a new entry.
- Supported types: plain text, rich text (RTF/HTML, with a plain-text copy kept), images (PNG/TIFF), file URLs, web URLs.
- A copy identical to any existing entry moves that entry to the top instead of creating a new one.
- Record the source app's bundle ID and name with each entry.
- **Done when:** copying in any app shows the new item in history within 1 s.

### F2. Quick panel
- A global hotkey (default ⌥⌘V) opens a floating `NSPanel` near the cursor. It doesn't take focus away from the current app's window.
- A search field at the top, results underneath. ↑/↓ moves through results, ↩ pastes, ⇧↩ pastes as plain text, ⌘1–9 picks quickly, ⌘P pins, ⌘⌫ deletes (plain ⌫ edits the search), ⇥/⇧⇥ cycles the filter chips, Esc closes.
- Each row shows a type icon, a preview (text snippet or image thumbnail), the source app and how long ago it was copied.
- **Done when:** the panel opens in under 100 ms and pasting inserts into the app you were using.

### F3. Search
- SQLite FTS5 index over text content **and** OCR text.
- Results come in as you type. Matching is by prefix and token. Filter chips: All / Text / Images / Links / Pinned.
- **Done when:** search across 10,000 entries returns results in under 50 ms.

### F4. Pinned items
- Pinned entries never expire and appear in their own section at the top.

### F5. Screen OCR capture
- A global hotkey (default ⌥⌘O) dims the screen and shows a crosshair. Drag to select an area.
- Capture the area with ScreenCaptureKit (`SCScreenshotManager`), then read it with Vision `RecognizeTextRequest` (accurate mode, language correction on).
- The recognized text opens in a small editor next to the captured area, with a preview of the area above it, so mistakes can be fixed before anything is copied. ⌘↩ (Copy) copies the edited text and saves it to history with the image attached; Esc (Cancel) or closing the window drops it. Focus then returns to the app the user was in.
- A setting in Text Recognition ("Edit captured text before copying", on by default) skips the editor: the text is copied and saved right away. A small HUD confirms it worked ("Copied 42 words").
- Tables (F5a) and barcodes are copied straight away, without the editor.
- Barcodes and QR codes in the same area are detected too (`DetectBarcodesRequest`). A found payload is offered as a separate result.
- **Done when:** the text of a typical paragraph is on the clipboard less than 1 s after the drag ends.
- The first recognition after a new build is installed can take up to a minute while macOS prepares Vision's models. ClipWhippet runs a small warm-up recognition in the background on the first launch of each build, so the user's first capture is fast. Normal launches skip it to keep idle memory low.

### F5a. Table capture
- Holding ⇧ while dragging the selection (or using a separate hotkey, default ⌥⌘T) runs `RecognizeDocumentsRequest` instead of plain text recognition. Language correction is off for tables, since it mangles numbers.
- Empty cells are re-read one at a time: each cell's position comes from its row and column neighbours, and the cropped, enlarged area is run through text recognition. This catches short cells (such as a lone digit) that the document recognizer skips.
- When a table is found, copy it as an HTML table plus TSV, so it pastes as a real table in Numbers, Excel, Pages and Mail. The panel's right-click menu offers "Copy as Markdown Table" and "Copy as CSV".
- When no table is found, fall back to the normal text result from F5.
- **Done when:** a screenshot of a simple grid table (up to 10×10) pastes into Numbers with its rows and columns intact.

### F6. Auto-OCR of copied images
- When an image is copied, run OCR in the background at low priority (utility QoS) and save the text to that entry's search index.
- Images are read one at a time, newest first, from a queue of images that haven't been read yet, so older images are caught up on when the setting is turned on. An image with no text is marked done with an empty result.
- Images with transparency are drawn onto white first, since dark text on a transparent background otherwise reads as nothing.
- A setting turns this on or off (on by default).

### F7. Drop to OCR
- Drop images or PDFs onto the menu bar icon or the open panel to extract their text. The menu also has "Read Text from File…" for picking files.
- PDF pages use their embedded text when they have some (exact and fast). Pages that are only images, such as scans, are rendered at 200 dpi with PDFKit and run through OCR. Pages are capped at 20.
- Each file becomes its own history entry, with the file name as its source and a thumbnail of the image or first page. The text is copied (several files are joined with blank lines).

### F8. Privacy
- Skip any clipboard item marked `org.nspasteboard.ConcealedType` or `org.nspasteboard.TransientType`, and anything from excluded apps. Default excluded apps are common password managers; users can edit the list.
- "Pause capture" in the menu, with options for 15 min, 1 hour or until turned back on.
- Retention: keep entries for 1 day, 7 days, 30 days (default), 90 days or forever. Also cap the item count (default 5,000). Pinned items are exempt from both.
- "Clear history" with a confirmation step.
- Everything stays local in `~/Library/Application Support/ClipWhippet/`.

### F9. Menu bar and settings
- Menu bar menu: recent 10 items, Capture text, Pause, Settings…, Check for Updates…, Quit.
- On first launch a welcome window lists the hotkeys and has buttons to grant Accessibility and Screen Recording.
- Settings tabs: General (hotkeys, launch at login via `SMAppService`, permission status, update checks), History (retention, item limit, clear history, excluded apps), Text Recognition (auto-OCR switch, edit captured text before copying, language: Automatic or one chosen language).

## Permissions
| Permission | Needed for | When to ask |
|---|---|---|
| Screen Recording | F5 capture | The first time capture is used |
| Accessibility | Pasting into other apps (sends ⌘V with `CGEvent`) | The first time a paste is triggered |

If Accessibility isn't granted, put the item on the clipboard and show "Copied — press ⌘V".

## Architecture
```
ClipWhippet app (AppKit NSStatusItem menu, LSUIElement; SwiftUI for the panel and settings)
├── PasteboardMonitor   — checks changeCount, normalizes items, applies privacy filters
├── Store (GRDB/SQLite) — entries, blobs on disk, FTS5 index, retention cleanup
├── OCRService          — Vision text and barcode requests (an actor, runs off the main thread)
├── CaptureController   — selection overlay + ScreenCaptureKit capture
├── PanelController     — NSPanel hosting the SwiftUI search UI
├── PasteService        — writes to the pasteboard and sends ⌘V
└── HotkeyManager       — global shortcuts (KeyboardShortcuts package)
```

### Data model
```
entry(id, kind, text, ocr_text, source_bundle_id, source_name,
      created_at, last_used_at, pinned, content_hash, blob_path)
entry_fts(text, ocr_text)   -- FTS5, kept in sync with triggers
```
Images are saved as files: the original under `blobs/`, plus a 256 px thumbnail.

### Dependencies
- GRDB.swift (SQLite and FTS5)
- KeyboardShortcuts (sindresorhus)
- Sparkle 2 (updates)
- Nothing else.

## Performance budgets
- Idle: under 30 MB memory, under 0.5% CPU.
- Install size under 10 MB.
- OCR runs only on demand or when an image is copied. Nothing runs continuously.

## Milestones
1. **M1:** history, panel, search, paste (F1–F4, F9 basics).
2. **M2:** screen capture with OCR, barcodes and tables (F5, F5a).
3. **M3:** auto-OCR, drop to OCR, privacy controls, settings (F6–F8).
4. **M4:** polish, Developer ID signing, notarization, DMG and the Sparkle appcast.

## Decisions
- **Distribution:** a notarized DMG with Sparkle updates (2026-11-27).
- **Minimum OS:** macOS 26 (2026-11-27).
- **Default hotkeys:** ⌥⌘V panel, ⌥⌘O text capture, ⌥⌘T table capture (2026-11-27).
- **Update hosting:** GitHub Releases hosts the DMGs. The Sparkle `appcast.xml` is served from GitHub Pages so its URL never changes (2026-11-27).
- **Name:** ClipWhippet. Bundle ID `com.clipwhippet.ClipWhippet` (2026-11-27).
- **Repository and feed:** github.com/paviem/ClipWhippet (public). The appcast is served from GitHub Pages at `https://paviem.github.io/ClipWhippet/appcast.xml` (2026-11-27).
- **License:** MIT (2026-11-27).
- **Signing:** Apple Development until a Developer ID certificate is bought; the release pipeline is ready for Developer ID and notarization (2026-11-27).

## Open questions
None right now.

## Later (post-v1)
Smart actions on detected data (`NSDataDetector`), text cleanup on paste, on-device translation, App Intents and Shortcuts, read aloud, watching a screenshot folder, Foundation Models actions, iCloud sync of pinned items.
