import AppKit
import PDFKit
import Testing
@testable import ClipWhippetCore

private func tempURL(_ name: String) -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipWhippetTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent(name)
}


/// A PDF whose pages hold real (selectable) text.
private func makeTextPDF(pages: [String]) -> URL {
    let url = tempURL("text.pdf")
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = CGContext(url as CFURL, mediaBox: &box, nil)!
    for text in pages {
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(at: NSPoint(x: 72, y: 680), withAttributes: [.font: NSFont.systemFont(ofSize: 28)])
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
    }
    context.closePDF()
    return url
}

/// A bitmap with text drawn on it.
private func textImage(_ text: String) -> CGImage {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 1000, height: 200).fill()
    (text as NSString).draw(at: NSPoint(x: 40, y: 80), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

/// A "scanned" PDF: the page is only a picture, with no text layer.
private func makeScannedPDF(text: String) -> URL {
    let url = tempURL("scan.pdf")
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    let context = CGContext(url as CFURL, mediaBox: &box, nil)!
    context.beginPDFPage(nil)
    context.setFillColor(.white)
    context.fill(box)
    context.draw(textImage(text), in: CGRect(x: 36, y: 600, width: 540, height: 108))
    context.endPDFPage()
    context.closePDF()
    return url
}

@Suite struct DocumentReaderTests {
    @Test func readsEmbeddedPDFText() async throws {
        let url = makeTextPDF(pages: ["First page words", "Second page words"])
        let result = try await DocumentReader.read(url)
        #expect(result.pages == 2)
        #expect(result.text.contains("First page words"))
        #expect(result.text.contains("Second page words"))
        #expect(result.preview != nil)
    }

    @Test func runsOCROnScannedPDF() async throws {
        let url = makeScannedPDF(text: "Scanned receipt 9921")
        #expect(PDFDocument(url: url)?.page(at: 0)?.string?.isEmpty ?? true, "test PDF must have no text layer")
        let result = try await DocumentReader.read(url)
        #expect(result.text.contains("Scanned receipt 9921"))
    }

    @Test func stopsAtPageLimit() async throws {
        let url = makeTextPDF(pages: (1...5).map { "Page number \($0)" })
        let result = try await DocumentReader.read(url, maxPages: 3)
        #expect(result.pages == 3)
        #expect(result.skippedPages == 2)
        #expect(result.text.contains("Page number 3"))
        #expect(!result.text.contains("Page number 4"))
    }

    @Test func readsImageFile() async throws {
        let url = tempURL("shot.png")
        try #require(DocumentReader.pngData(textImage("Dropped image text"))).write(to: url)
        let result = try await DocumentReader.read(url)
        #expect(result.text.contains("Dropped image text"))
        #expect(result.pages == 1)
    }

    /// Black text on a transparent background, as exported PDF pages often are.
    @Test func readsTextOnTransparentBackground() async throws {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        ("Transparent label text" as NSString).draw(at: NSPoint(x: 40, y: 80), withAttributes: [
            .font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
        let url = tempURL("transparent.png")
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)

        let result = try await DocumentReader.read(url)
        #expect(result.text.contains("Transparent label text"))
    }

    @Test func rejectsOtherFiles() async throws {
        let url = tempURL("notes.txt")
        try Data("hello".utf8).write(to: url)
        #expect(!DocumentReader.canRead(url))
        await #expect(throws: DocumentReader.ReadError.self) { try await DocumentReader.read(url) }
    }

    @Test func recognizesWithChosenLanguage() async throws {
        let text = try await OCRService.recognizeText(in: textImage("Bonjour le monde"), languages: ["fr-FR"])
        #expect(text.contains("Bonjour le monde"))
        #expect(OCRService.supportedLanguages.contains { $0.hasPrefix("fr") })
    }
}

@Suite struct AutoOCRStoreTests {
    private func makeStore() throws -> Store {
        try Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent("ClipWhippetTests-\(UUID().uuidString)"))
    }

    @Test func queueReturnsUnreadImagesNewestFirst() throws {
        let store = try makeStore()
        let png = try #require(DocumentReader.pngData(textImage("one")))
        let png2 = try #require(DocumentReader.pngData(textImage("two")))
        let older = try store.save(CapturedItem(.image(data: png, type: "public.png")), now: Date(timeIntervalSince1970: 10))
        let newer = try store.save(CapturedItem(.image(data: png2, type: "public.png")), now: Date(timeIntervalSince1970: 20))
        try store.save(CapturedItem(.text("not an image")))

        #expect(try store.imagesNeedingOCR(limit: 5).map(\.id) == [newer.id, older.id])

        // An empty result marks the image as done.
        try store.setOCRText("", id: newer.id!)
        try store.setOCRText("found words", id: older.id!)
        #expect(try store.imagesNeedingOCR(limit: 5).isEmpty)
        #expect(try store.entries(matching: "found").map(\.id) == [older.id])
    }

    @Test func captureWithoutImageKeepsText() throws {
        let store = try makeStore()
        let entry = try store.save(CapturedItem(.capture(text: "from a file", image: nil)))
        #expect(entry.kind == .text)
        #expect(entry.blobPath == nil)
        #expect(try store.entries(matching: "file").count == 1)
    }

    @Test func captureWithBadImageKeepsText() throws {
        let store = try makeStore()
        let entry = try store.save(CapturedItem(.capture(text: "still saved", image: Data([1, 2, 3]))))
        #expect(entry.thumbPath == nil)
        #expect(try store.count() == 1)
    }
}
