import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Reads the text in an image or PDF file, for drag-and-drop OCR.
public enum DocumentReader {
    public struct Result: Sendable {
        public var text: String
        /// PNG of the image, or of the first PDF page, for the history thumbnail.
        public var preview: Data?
        /// Pages read (1 for images).
        public var pages: Int
        /// Pages in the PDF beyond the limit, which were skipped.
        public var skippedPages: Int
    }

    public enum ReadError: LocalizedError {
        case unsupported(String)
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .unsupported(let name): "\(name) isn't an image or PDF."
            case .unreadable(let name): "Couldn't open \(name)."
            }
        }
    }

    public static let maxPDFPages = 20

    public static func canRead(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    public static func read(_ url: URL, languages: [String] = [], maxPages: Int = maxPDFPages) async throws -> Result {
        let name = url.lastPathComponent
        guard let type = UTType(filenameExtension: url.pathExtension) else { throw ReadError.unsupported(name) }

        if type.conforms(to: .pdf) {
            return try await readPDF(url, languages: languages, maxPages: maxPages)
        }
        guard type.conforms(to: .image) else { throw ReadError.unsupported(name) }

        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ReadError.unreadable(name)
        }
        let text = try await OCRService.recognizeText(in: image, languages: languages)
        return Result(text: text, preview: data, pages: 1, skippedPages: 0)
    }

    /// Uses a page's embedded text when it has some (exact and fast) and runs OCR on
    /// pages that are only images, such as scans.
    static func readPDF(_ url: URL, languages: [String], maxPages: Int) async throws -> Result {
        let name = url.lastPathComponent
        guard let document = PDFDocument(url: url) else { throw ReadError.unreadable(name) }
        if document.isLocked { throw ReadError.unreadable(name) }

        let count = min(document.pageCount, maxPages)
        var pages: [String] = []
        var preview: Data?
        for index in 0..<count {
            guard let page = document.page(at: index) else { continue }
            let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rendered = render(page)
            if index == 0, let rendered { preview = pngData(rendered) }

            if !embedded.isEmpty {
                pages.append(embedded)
            } else if let rendered {
                let text = try await OCRService.recognizeText(in: rendered, languages: languages)
                if !text.isEmpty { pages.append(text) }
            }
        }
        return Result(text: pages.joined(separator: "\n\n"), preview: preview, pages: count,
                      skippedPages: max(document.pageCount - count, 0))
    }

    /// Renders a page at about 200 dpi, which is plenty for OCR, on a white background.
    static func render(_ page: PDFPage, dpi: CGFloat = 200) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale = dpi / 72
        let width = Int(bounds.width * scale), height = Int(bounds.height * scale)
        guard width > 0, height > 0, width * height < 60_000_000,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        page.draw(with: .mediaBox, to: context)
        return context.makeImage()
    }

    public static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}
