import CryptoKit
import Foundation

/// The app that was in front when something was copied.
public struct SourceApp: Sendable, Equatable {
    public var bundleID: String?
    public var name: String?

    public init(bundleID: String?, name: String?) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Something read off the pasteboard, ready to be saved. Holds only plain values, so it can
/// leave the main thread for hashing, thumbnailing and disk writes.
public struct CapturedItem: Sendable, Equatable {
    public enum Payload: Sendable, Equatable {
        case text(String)
        case url(String)
        /// Rich text keeps its plain form for search and plain-text paste.
        case richText(plain: String, data: Data, type: String)
        case image(data: Data, type: String)
        /// File-system paths.
        case files([String])
        /// Text recognized in a screen capture or dropped file, with the image kept for reference.
        case capture(text: String, image: Data?)
        /// A table recognized in a screen capture.
        case table(rows: [[String]], image: Data?)
    }

    public var payload: Payload
    public var source: SourceApp?

    public init(_ payload: Payload, source: SourceApp? = nil) {
        self.payload = payload
        self.source = source
    }

    public var kind: EntryKind {
        switch payload {
        case .text, .capture: .text
        case .url: .url
        case .richText: .richText
        case .image: .image
        case .files: .file
        case .table: .table
        }
    }

    /// The text saved to the entry and indexed for search.
    public var plainText: String? {
        switch payload {
        case .text(let s), .url(let s), .capture(let s, _): s
        case .richText(let plain, _, _): plain
        case .image: nil
        case .files(let paths): paths.joined(separator: "\n")
        case .table(let rows, _): TableFormatter.tsv(rows)
        }
    }

    /// Identity used to spot repeat copies. Rich text is keyed by its plain text, so the same
    /// words copied with different styling count as one entry.
    public var contentHash: String {
        var hasher = SHA256()
        hasher.update(data: Data(kind.rawValue.utf8))
        hasher.update(data: Data([0]))
        switch payload {
        case .image(let data, _):
            hasher.update(data: data)
        default:
            hasher.update(data: Data((plainText ?? "").utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
