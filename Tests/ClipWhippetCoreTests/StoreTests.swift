import AppKit
import Foundation
import Testing
@testable import ClipWhippetCore

private func makeStore() throws -> Store {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("ClipWhippetTests-\(UUID().uuidString)", isDirectory: true)
    return try Store(directory: dir)
}

/// A small solid-colour PNG for image tests.
private func samplePNG(width: Int = 600, height: Int = 400) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.systemTeal.setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

@Suite struct StoreTests {
    @Test func savesAndDeduplicatesText() throws {
        let store = try makeStore()
        let first = try store.save(CapturedItem(.text("Hello world")), now: Date(timeIntervalSince1970: 100))
        try store.save(CapturedItem(.text("Something else")), now: Date(timeIntervalSince1970: 200))
        let again = try store.save(CapturedItem(.text("Hello world")), now: Date(timeIntervalSince1970: 300))

        #expect(try store.count() == 2)
        #expect(again.id == first.id)
        #expect(again.lastUsedAt == Date(timeIntervalSince1970: 300))
        #expect(try store.recent(limit: 1).first?.text == "Hello world")
    }

    @Test func searchMatchesWordPrefixes() throws {
        let store = try makeStore()
        try store.save(CapturedItem(.text("The quarterly report is ready")))
        try store.save(CapturedItem(.url("https://example.com/docs")))
        try store.save(CapturedItem(.text("Grocery list: eggs, milk")))

        #expect(try store.entries(matching: "quart rep").map(\.text) == ["The quarterly report is ready"])
        #expect(try store.entries(matching: "exam").first?.kind == .url)
        #expect(try store.entries(matching: "nothinglikethis").isEmpty)
        #expect(try store.entries(matching: "").count == 3)
        #expect(try store.entries(matching: "   ").count == 3)
    }

    @Test func searchIgnoresAccentsAndCase() throws {
        let store = try makeStore()
        try store.save(CapturedItem(.text("Café Crème")))
        #expect(try store.entries(matching: "cafe creme").count == 1)
    }

    @Test func searchHandlesPunctuationSafely() throws {
        let store = try makeStore()
        try store.save(CapturedItem(.text("he said \"hi\" (twice) - ok*")))
        #expect(try store.entries(matching: "\"hi\" (tw").count == 1)
        // Characters that are FTS5 syntax must not throw.
        _ = try store.entries(matching: "*")
        _ = try store.entries(matching: "AND OR NOT")
        _ = try store.entries(matching: "\"")
    }

    @Test func filtersByKind() throws {
        let store = try makeStore()
        try store.save(CapturedItem(.text("plain")))
        try store.save(CapturedItem(.richText(plain: "styled", data: Data("{\\rtf1 styled}".utf8), type: "public.rtf")))
        try store.save(CapturedItem(.url("https://apple.com")))
        try store.save(CapturedItem(.image(data: samplePNG(), type: "public.png")))

        #expect(Set(try store.entries(filter: .text).map(\.kind)) == [.text, .richText])
        #expect(try store.entries(filter: .links).map(\.kind) == [.url])
        #expect(try store.entries(filter: .images).map(\.kind) == [.image])
    }

    @Test func pinnedComeFirstAndSurvivePruning() throws {
        let store = try makeStore()
        let old = try store.save(CapturedItem(.text("keep me")), now: Date(timeIntervalSince1970: 1))
        try store.setPinned(true, id: old.id!)
        for i in 0..<5 {
            try store.save(CapturedItem(.text("item \(i)")), now: Date(timeIntervalSince1970: 1000 + Double(i)))
        }

        #expect(try store.entries().first?.text == "keep me")
        #expect(try store.entries(filter: .pinned).map(\.text) == ["keep me"])

        let removed = try store.prune(olderThan: Date(timeIntervalSince1970: 1002), keepingAtMost: 2)
        #expect(removed == 3)
        #expect(Set(try store.entries().compactMap(\.text)) == ["keep me", "item 4", "item 3"])
    }

    @Test func imagesGetPNGBlobAndThumbnail() throws {
        let store = try makeStore()
        let entry = try store.save(CapturedItem(.image(data: samplePNG(), type: "public.png")))

        let blob = try #require(entry.blobPath)
        let thumb = try #require(entry.thumbPath)
        #expect(FileManager.default.fileExists(atPath: store.blobs.url(for: blob).path))
        let thumbImage = try #require(NSImage(contentsOf: store.blobs.url(for: thumb)))
        #expect(max(thumbImage.representations[0].pixelsWide, thumbImage.representations[0].pixelsHigh) <= BlobStore.thumbnailMaxPixels)

        try store.delete(id: entry.id!)
        #expect(!FileManager.default.fileExists(atPath: store.blobs.url(for: blob).path))
        #expect(!FileManager.default.fileExists(atPath: store.blobs.url(for: thumb).path))
    }

    @Test func tiffIsConvertedToPNG() throws {
        let store = try makeStore()
        let tiff = try #require(NSImage(data: samplePNG())?.tiffRepresentation)
        let entry = try store.save(CapturedItem(.image(data: tiff, type: "public.tiff")))
        let data = try #require(store.blobs.data(at: entry.blobPath!))
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(data.count < tiff.count)
    }

    @Test func ocrTextIsSearchable() throws {
        let store = try makeStore()
        let entry = try store.save(CapturedItem(.image(data: samplePNG(), type: "public.png")))
        try store.setOCRText("Invoice number 4417", id: entry.id!)
        #expect(try store.entries(matching: "invoice 4417").map(\.id) == [entry.id])
    }

    @Test func clearKeepsPinned() throws {
        let store = try makeStore()
        let pinned = try store.save(CapturedItem(.text("pinned")))
        try store.setPinned(true, id: pinned.id!)
        try store.save(CapturedItem(.text("loose")))
        try store.clearUnpinned()
        #expect(try store.entries().map(\.text) == ["pinned"])
    }

    @Test func searchStaysFastWithTenThousandEntries() throws {
        let store = try makeStore()
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet"]
        let base = Date()
        for i in 0..<10_000 {
            let text = "\(words[i % 10]) \(words[(i / 10) % 10]) note number \(i)"
            try store.save(CapturedItem(.text(text)), now: base.addingTimeInterval(Double(i)))
        }
        let clock = ContinuousClock()
        let elapsed = try clock.measure {
            _ = try store.entries(matching: "char del")
        }
        #expect(elapsed < .milliseconds(50), "search took \(elapsed)")
    }
}

@Suite struct EntryPreviewTests {
    @Test func collapsesWhitespace() {
        let entry = Entry(id: 1, kind: .text, text: "  line one\n\n   line two\t end ", ocrText: nil,
                          sourceBundleID: nil, sourceName: nil, createdAt: .now, lastUsedAt: .now,
                          pinned: false, contentHash: "x", blobPath: nil, blobType: nil, thumbPath: nil)
        #expect(entry.previewText == "line one line two end")
    }

    @Test func filesShowNames() {
        let entry = Entry(id: 1, kind: .file, text: "/Users/me/a.txt\n/Users/me/b.png", ocrText: nil,
                          sourceBundleID: nil, sourceName: nil, createdAt: .now, lastUsedAt: .now,
                          pinned: false, contentHash: "x", blobPath: nil, blobType: nil, thumbPath: nil)
        #expect(entry.previewText == "a.txt, b.png")
    }
}
