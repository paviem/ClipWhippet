import CoreGraphics
import Foundation
import Vision

/// On-device text, barcode and table recognition using Vision. Nothing leaves the Mac.
public enum OCRService {
    /// Recognizes text, one line per recognized line, in reading order.
    /// - Parameter languages: BCP 47 codes such as `en-US`, most preferred first.
    ///   Empty means detect the language automatically.
    public static func recognizeText(in image: CGImage, languages: [String] = []) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        apply(languages, to: &request)
        let observations = try await request.perform(on: flattenedOnWhite(image))
        return observations
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    /// Images with transparency (exported PDF pages, logos, stickers) often have dark text on
    /// a transparent background, which Vision reads as dark on dark. Draw them onto white.
    static func flattenedOnWhite(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return image
        default:
            break
        }
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    /// Languages Vision can read, as BCP 47 codes, in Vision's order.
    public static var supportedLanguages: [String] {
        RecognizeTextRequest().supportedRecognitionLanguages.map { $0.minimalIdentifier }
    }

    static func apply(_ languages: [String], to request: inout RecognizeTextRequest) {
        if languages.isEmpty {
            request.automaticallyDetectsLanguage = true
        } else {
            request.automaticallyDetectsLanguage = false
            request.recognitionLanguages = languages.map { Locale.Language(identifier: $0) }
        }
    }

    /// Payloads of QR codes and barcodes, in the order found, without duplicates.
    public static func detectBarcodes(in image: CGImage) async throws -> [String] {
        let request = DetectBarcodesRequest()
        let observations = try await request.perform(on: image)
        var seen = Set<String>()
        return observations.compactMap(\.payloadString).filter { seen.insert($0).inserted }
    }

    /// Tables found in the image, each as rows of cell strings, plus the full document text.
    public static func recognizeDocument(in image: CGImage, languages: [String] = []) async throws -> (tables: [[[String]]], text: String) {
        var request = RecognizeDocumentsRequest()
        // Tables are mostly numbers and short labels; language correction drops or changes those.
        request.textRecognitionOptions.useLanguageCorrection = false
        if languages.isEmpty {
            request.textRecognitionOptions.automaticallyDetectLanguage = true
        } else {
            request.textRecognitionOptions.automaticallyDetectLanguage = false
            request.textRecognitionOptions.recognitionLanguages = languages.map { Locale.Language(identifier: $0) }
        }
        let flattened = flattenedOnWhite(image)
        let observations = try await request.perform(on: flattened)

        var tables: [[[String]]] = []
        var texts: [String] = []
        for observation in observations {
            let document = observation.document
            texts.append(document.text.transcript)
            for table in document.tables {
                let cells = table.rows.flatMap { $0 }.map {
                    TableCell(
                        row: $0.rowRange.lowerBound, column: $0.columnRange.lowerBound,
                        text: $0.content.text.transcript, box: $0.content.boundingRegion.boundingBox.cgRect
                    )
                }
                var grid = TableFormatter.grid(from: cells)
                await fillEmptyCells(&grid, cells: cells, image: flattened)
                if !TableFormatter.isEmpty(grid) { tables.append(grid) }
            }
        }
        return (tables, texts.joined(separator: "\n"))
    }

    /// The document recognizer sometimes skips very short cells, such as a lone digit.
    /// For each empty cell, this works out where it sits from the other cells in its row and
    /// column, then reads that spot on its own, enlarged, which catches short text reliably.
    static func fillEmptyCells(_ grid: inout [[String]], cells: [TableCell], image: CGImage, limit: Int = 40) async {
        let filled = cells.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.box != nil }
        var rowSpans: [Int: ClosedRange<CGFloat>] = [:]
        var columnSpans: [Int: ClosedRange<CGFloat>] = [:]
        for cell in filled {
            guard let box = cell.box else { continue }
            rowSpans[cell.row] = rowSpans[cell.row].map { min($0.lowerBound, box.minY)...max($0.upperBound, box.maxY) } ?? box.minY...box.maxY
            columnSpans[cell.column] = columnSpans[cell.column].map { min($0.lowerBound, box.minX)...max($0.upperBound, box.maxX) } ?? box.minX...box.maxX
        }

        var attempts = 0
        for row in grid.indices {
            for column in grid[row].indices where grid[row][column].isEmpty {
                guard attempts < limit, let ys = rowSpans[row], let xs = columnSpans[column] else { continue }
                attempts += 1
                // Normalized, lower-left origin. Pad generously: short text is narrower than its column.
                let padX = (xs.upperBound - xs.lowerBound) * 0.15 + 0.01
                let padY = (ys.upperBound - ys.lowerBound) * 0.25
                let rect = CGRect(x: xs.lowerBound - padX, y: ys.lowerBound - padY,
                                  width: xs.upperBound - xs.lowerBound + padX * 2,
                                  height: ys.upperBound - ys.lowerBound + padY * 2)
                if let text = try? await recognizeShortText(in: image, normalizedRect: rect), !text.isEmpty {
                    grid[row][column] = TableFormatter.clean(text)
                }
            }
        }
    }

    /// Reads a small area of an image after enlarging it onto a white canvas.
    static func recognizeShortText(in image: CGImage, normalizedRect: CGRect) async throws -> String {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        // Convert to pixel coordinates with a top-left origin, as CGImage cropping expects.
        let clamped = normalizedRect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !clamped.isNull, clamped.width > 0, clamped.height > 0 else { return "" }
        let pixelRect = CGRect(x: clamped.minX * width, y: (1 - clamped.maxY) * height,
                               width: clamped.width * width, height: clamped.height * height).integral
        guard let crop = image.cropping(to: pixelRect) else { return "" }

        let scale: CGFloat = 3, margin: CGFloat = 40
        let canvasSize = CGSize(width: CGFloat(crop.width) * scale + margin * 2, height: CGFloat(crop.height) * scale + margin * 2)
        guard let context = CGContext(
            data: nil, width: Int(canvasSize.width), height: Int(canvasSize.height), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return "" }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: canvasSize))
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: margin, y: margin, width: CGFloat(crop.width) * scale, height: CGFloat(crop.height) * scale))
        guard let enlarged = context.makeImage() else { return "" }

        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let observations = try await request.perform(on: enlarged)
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
    }
}

/// One recognized table cell. Cells that span several rows or columns are placed at their
/// top-left position; the rest of the span is left empty.
public struct TableCell: Sendable, Equatable {
    public var row: Int
    public var column: Int
    public var text: String
    /// Where the cell's text sits, normalized to 0–1 with the origin at the lower left.
    public var box: CGRect?

    public init(row: Int, column: Int, text: String, box: CGRect? = nil) {
        self.row = row
        self.column = column
        self.text = text
        self.box = box
    }
}

/// Converts table rows to the formats people paste into: TSV (spreadsheets), CSV, Markdown and HTML.
public enum TableFormatter {
    /// Builds a rectangular grid from cells, with cell text cleaned to a single line.
    public static func grid(from cells: [TableCell]) -> [[String]] {
        guard let rows = cells.map(\.row).max(), let columns = cells.map(\.column).max() else { return [] }
        var grid = Array(repeating: Array(repeating: "", count: columns + 1), count: rows + 1)
        for cell in cells where cell.row >= 0 && cell.column >= 0 {
            grid[cell.row][cell.column] = clean(cell.text)
        }
        return grid
    }

    public static func isEmpty(_ rows: [[String]]) -> Bool {
        rows.allSatisfy { $0.allSatisfy(\.isEmpty) }
    }

    /// Collapses tabs, newlines and repeated spaces so a cell fits on one line of TSV.
    public static func clean(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func tsv(_ rows: [[String]]) -> String {
        rows.map { $0.map(clean).joined(separator: "\t") }.joined(separator: "\n")
    }

    /// Splits TSV made by `tsv(_:)` back into rows.
    public static func rows(fromTSV tsv: String) -> [[String]] {
        tsv.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    /// RFC 4180 CSV: fields with commas, quotes or line breaks are quoted.
    public static func csv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { field in
                if field.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) {
                    return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                }
                return field
            }.joined(separator: ",")
        }.joined(separator: "\r\n")
    }

    /// A GitHub-style Markdown table. The first row is the header.
    public static func markdown(_ rows: [[String]]) -> String {
        guard let header = rows.first else { return "" }
        let width = rows.map(\.count).max() ?? 0
        func line(_ row: [String]) -> String {
            let padded = row + Array(repeating: "", count: width - row.count)
            return "| " + padded.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |"
        }
        let separator = "| " + Array(repeating: "---", count: width).joined(separator: " | ") + " |"
        return ([line(header), separator] + rows.dropFirst().map(line)).joined(separator: "\n")
    }

    /// An HTML table, which Numbers, Excel, Pages and Mail paste as a real table.
    public static func html(_ rows: [[String]]) -> String {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        let body = rows.map { row in
            "<tr>" + row.map { "<td>\(escape($0))</td>" }.joined() + "</tr>"
        }.joined()
        return "<meta charset=\"utf-8\"><table>\(body)</table>"
    }

    public static func dimensions(_ rows: [[String]]) -> (rows: Int, columns: Int) {
        (rows.count, rows.map(\.count).max() ?? 0)
    }
}
