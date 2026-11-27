import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Testing
@testable import ClipWhippetCore

/// Draws into a white bitmap and returns it as a CGImage.
private func render(width: Int, height: Int, _ draw: (CGRect) -> Void) -> CGImage {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    NSColor.white.setFill()
    bounds.fill()
    draw(bounds)
    NSGraphicsContext.restoreGraphicsState()
    return rep.cgImage!
}

private func drawText(_ text: String, at point: CGPoint, size: CGFloat = 36) {
    (text as NSString).draw(at: point, withAttributes: [
        .font: NSFont.systemFont(ofSize: size),
        .foregroundColor: NSColor.black,
    ])
}

@Suite struct OCRTests {
    @Test func recognizesPrintedText() async throws {
        let image = render(width: 900, height: 220) { _ in
            drawText("Invoice number 4417", at: CGPoint(x: 40, y: 130))
            drawText("Due on 12 December", at: CGPoint(x: 40, y: 50))
        }
        let text = try await OCRService.recognizeText(in: image)
        #expect(text.contains("Invoice number 4417"))
        #expect(text.contains("Due on 12 December"))
        #expect(text.firstIndex(of: "I")! < text.firstIndex(of: "D")!, "lines should be in reading order")
    }

    @Test func blankImageHasNoText() async throws {
        let image = render(width: 400, height: 200) { _ in }
        #expect(try await OCRService.recognizeText(in: image).isEmpty)
    }

    @Test func readsQRCode() async throws {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("https://example.com/whippet".utf8)
        let qr = try #require(filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)))
        let cg = try #require(CIContext().createCGImage(qr, from: qr.extent))
        let image = render(width: 500, height: 500) { _ in
            NSGraphicsContext.current?.cgContext.draw(cg, in: CGRect(x: 50, y: 50, width: cg.width, height: cg.height))
        }
        #expect(try await OCRService.detectBarcodes(in: image) == ["https://example.com/whippet"])
    }

    @Test func recognizesGridTable() async throws {
        let rows = [["Name", "Qty", "Price"], ["Apples", "4", "2.50"], ["Pears", "12", "3.10"], ["Plums", "7", "1.95"]]
        let cellW: CGFloat = 260, cellH: CGFloat = 70, margin: CGFloat = 40
        let width = Int(margin * 2 + cellW * 3), height = Int(margin * 2 + cellH * 4)
        let image = render(width: width, height: height) { _ in
            NSColor.black.setStroke()
            for (r, row) in rows.enumerated() {
                for (c, value) in row.enumerated() {
                    let rect = CGRect(x: margin + CGFloat(c) * cellW,
                                      y: CGFloat(height) - margin - CGFloat(r + 1) * cellH,
                                      width: cellW, height: cellH)
                    let path = NSBezierPath(rect: rect)
                    path.lineWidth = 2
                    path.stroke()
                    drawText(value, at: CGPoint(x: rect.minX + 16, y: rect.minY + 16), size: 30)
                }
            }
        }
        let result = try await OCRService.recognizeDocument(in: image)
        let table = try #require(result.tables.first, "no table found; text was: \(result.text)")
        #expect(table == rows)
    }

    /// Borderless tables with a lone digit (which the document recognizer tends to skip)
    /// and a genuinely empty cell, which must stay empty.
    @Test func borderlessTableKeepsShortCellsAndBlanks() async throws {
        let rows = [["Fruit", "Qty", "Price", "Origin"],
                    ["Apples", "4", "2.50", "Kent"],
                    ["Pears", "12", "", "Somerset"],
                    ["Plums", "7", "1.95", "Devon"],
                    ["Cherries", "30", "4.20", "Kent"]]
        let columnX: [CGFloat] = [60, 400, 620, 860]
        let rowH: CGFloat = 80
        let width = 1200, height = Int(rowH) * rows.count + 80
        let image = render(width: width, height: height) { _ in
            for (r, row) in rows.enumerated() {
                for (c, value) in row.enumerated() where !value.isEmpty {
                    drawText(value, at: CGPoint(x: columnX[c], y: CGFloat(height) - 60 - CGFloat(r + 1) * rowH + 20), size: 40)
                }
            }
        }
        let result = try await OCRService.recognizeDocument(in: image)
        let table = try #require(result.tables.first, "no table found; text was: \(result.text)")
        #expect(table == rows)
    }
}

@Suite struct TableFormatterTests {
    let rows = [["Name", "Note"], ["Ann", "says \"hi\", twice"], ["Bo|b", ""]]

    @Test func tsvRoundTrips() {
        let tsv = TableFormatter.tsv(rows)
        #expect(tsv == "Name\tNote\nAnn\tsays \"hi\", twice\nBo|b\t")
        #expect(TableFormatter.rows(fromTSV: tsv) == rows)
    }

    @Test func cleansCellWhitespace() {
        #expect(TableFormatter.tsv([["a\tb", "line\nbreak  here"]]) == "a b\tline break here")
    }

    @Test func csvQuotesWhenNeeded() {
        #expect(TableFormatter.csv(rows) == "Name,Note\r\nAnn,\"says \"\"hi\"\", twice\"\r\nBo|b,")
    }

    @Test func markdownHasHeaderAndEscapesPipes() {
        #expect(TableFormatter.markdown(rows) == """
        | Name | Note |
        | --- | --- |
        | Ann | says "hi", twice |
        | Bo\\|b |  |
        """)
    }

    @Test func htmlEscapes() {
        #expect(TableFormatter.html([["<b>", "a & b"]]) == "<meta charset=\"utf-8\"><table><tr><td>&lt;b&gt;</td><td>a &amp; b</td></tr></table>")
    }

    @Test func gridPlacesCellsAndFillsGaps() {
        let grid = TableFormatter.grid(from: [
            TableCell(row: 0, column: 0, text: "A"),
            TableCell(row: 1, column: 2, text: "C\n2"),
        ])
        #expect(grid == [["A", "", ""], ["", "", "C 2"]])
    }

    @Test func tableEntriesStoreTSVAndHTML() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipWhippetTests-\(UUID().uuidString)")
        let store = try Store(directory: dir)
        let entry = try store.save(CapturedItem(.table(rows: rows, image: nil)))
        #expect(entry.kind == .table)
        #expect(entry.tableRows == rows)
        #expect(entry.previewText == "Table 3 × 2: Name, Note")
        let html = String(decoding: try #require(store.blobs.data(at: entry.blobPath!)), as: UTF8.self)
        #expect(html.contains("<td>Ann</td>"))
        #expect(try store.entries(matching: "ann", filter: .text).map(\.id) == [entry.id])
    }
}
