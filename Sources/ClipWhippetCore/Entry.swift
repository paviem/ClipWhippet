import Foundation
import GRDB

/// What kind of thing was copied.
public enum EntryKind: String, Codable, Sendable, CaseIterable {
    case text
    case richText = "rich_text"
    case image
    case file
    case url
    /// A table captured from the screen. `text` holds it as TSV; the blob is an HTML table.
    case table
}

/// One item in the clipboard history.
public struct Entry: Codable, Sendable, Hashable, Identifiable, FetchableRecord, MutablePersistableRecord {
    public static let databaseTableName = "entry"

    public var id: Int64?
    public var kind: EntryKind
    /// Plain-text form of the item. For files, one path per line. Nil for images.
    public var text: String?
    /// Text recognized in an image (filled by OCR in a later milestone).
    public var ocrText: String?
    public var sourceBundleID: String?
    public var sourceName: String?
    public var createdAt: Date
    public var lastUsedAt: Date
    public var pinned: Bool
    /// SHA-256 of the kind and primary content. Unique: a repeat copy bumps the existing entry.
    public var contentHash: String
    /// Path of the stored image or rich-text data, relative to the store's directory.
    public var blobPath: String?
    /// Uniform type identifier of the blob, such as `public.png` or `public.rtf`.
    public var blobType: String?
    /// Path of a 256 px thumbnail for images, relative to the store's directory.
    public var thumbPath: String?

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id, kind, text, pinned
        case ocrText = "ocr_text"
        case sourceBundleID = "source_bundle_id"
        case sourceName = "source_name"
        case createdAt = "created_at"
        case lastUsedAt = "last_used_at"
        case contentHash = "content_hash"
        case blobPath = "blob_path"
        case blobType = "blob_type"
        case thumbPath = "thumb_path"
    }

    public typealias Columns = CodingKeys

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

extension Entry {
    /// A short, single-line description for lists and menus.
    public var previewText: String {
        switch kind {
        case .image:
            if let ocr = ocrText.flatMap(Self.firstLine), !ocr.isEmpty { return ocr }
            return "Image"
        case .file:
            let names = (text ?? "")
                .split(separator: "\n")
                .map { URL(fileURLWithPath: String($0)).lastPathComponent }
            return names.isEmpty ? "File" : names.joined(separator: ", ")
        case .table:
            let rows = tableRows
            let size = TableFormatter.dimensions(rows)
            let header = rows.first?.filter { !$0.isEmpty }.joined(separator: ", ") ?? ""
            return Self.collapsed("Table \(size.rows) × \(size.columns): \(header)")
        case .text, .richText, .url:
            return Self.collapsed(text ?? "")
        }
    }

    /// The cells of a table entry; empty for other kinds.
    public var tableRows: [[String]] {
        kind == .table ? TableFormatter.rows(fromTSV: text ?? "") : []
    }

    /// Collapses runs of whitespace and newlines and caps the length.
    static func collapsed(_ string: String, limit: Int = 300) -> String {
        let prefix = string.prefix(limit * 2)
        let words = prefix.split(whereSeparator: { $0.isWhitespace })
        let joined = words.joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit)) + "…" : joined
    }

    static func firstLine(_ string: String) -> String? {
        string.split(whereSeparator: \.isNewline).first.map { collapsed(String($0)) }
    }
}

/// Filter chips in the quick panel.
public enum EntryFilter: String, CaseIterable, Sendable, Identifiable {
    case all, text, images, links, pinned

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .images: "Images"
        case .links: "Links"
        case .pinned: "Pinned"
        }
    }
}
