import AppKit

/// Turns the contents of a pasteboard into a `CapturedItem`, or nil when there's nothing worth
/// keeping or the item is marked private. Call on the main thread.
public enum PasteboardReader {
    /// Marker types from nspasteboard.org that password managers and similar apps set.
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    public static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")

    public static let maxTextLength = 2_000_000
    public static let maxImageBytes = 50 * 1024 * 1024

    public static func read(_ pasteboard: NSPasteboard, source: SourceApp? = nil) -> CapturedItem? {
        guard let types = pasteboard.types, !types.isEmpty else { return nil }
        if types.contains(concealedType) || types.contains(transientType) { return nil }

        // Files copied in Finder.
        if types.contains(.fileURL),
           let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return CapturedItem(.files(urls.map(\.path)), source: source)
        }

        // Text wins over images: apps such as Word also put a picture of the text on the pasteboard.
        if let string = pasteboard.string(forType: .string),
           string.utf16.count <= maxTextLength {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if isWebURL(trimmed) {
                    return CapturedItem(.url(trimmed), source: source)
                }
                if let rtf = pasteboard.data(forType: .rtf) {
                    return CapturedItem(.richText(plain: string, data: rtf, type: NSPasteboard.PasteboardType.rtf.rawValue), source: source)
                }
                if let html = pasteboard.data(forType: .html) {
                    return CapturedItem(.richText(plain: string, data: html, type: NSPasteboard.PasteboardType.html.rawValue), source: source)
                }
                return CapturedItem(.text(string), source: source)
            }
        }

        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), !data.isEmpty, data.count <= maxImageBytes {
                return CapturedItem(.image(data: data, type: type.rawValue), source: source)
            }
        }
        return nil
    }

    /// True for a single http(s) link with no surrounding text.
    public static func isWebURL(_ string: String) -> Bool {
        guard !string.contains(where: \.isWhitespace),
              let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty else { return false }
        return true
    }
}
