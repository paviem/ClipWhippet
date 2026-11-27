import Foundation
import GRDB

/// The clipboard history: a SQLite database with an FTS5 index, plus blob files.
/// Safe to use from any thread; GRDB serializes database access.
public final class Store: Sendable {
    public let directory: URL
    public let blobs: BlobStore
    private let dbQueue: DatabaseQueue

    public init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.directory = directory
        blobs = try BlobStore(root: directory)
        dbQueue = try DatabaseQueue(path: directory.appendingPathComponent("history.sqlite").path)
        try Self.migrator.migrate(dbQueue)
    }

    /// The default location: `~/Library/Application Support/ClipWhippet/`.
    public static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("ClipWhippet", isDirectory: true)
    }

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "entry") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("kind", .text).notNull()
                t.column("text", .text)
                t.column("ocr_text", .text)
                t.column("source_bundle_id", .text)
                t.column("source_name", .text)
                t.column("created_at", .datetime).notNull()
                t.column("last_used_at", .datetime).notNull().indexed()
                t.column("pinned", .boolean).notNull().defaults(to: false)
                t.column("content_hash", .text).notNull().unique()
                t.column("blob_path", .text)
                t.column("blob_type", .text)
                t.column("thumb_path", .text)
            }
            // External-content FTS5 table kept in sync with `entry` by triggers.
            try db.create(virtualTable: "entry_fts", using: FTS5()) { t in
                t.synchronize(withTable: "entry")
                t.tokenizer = .unicode61()
                t.prefixes = [2, 3]
                t.column("text")
                t.column("ocr_text")
            }
        }
        return migrator
    }

    // MARK: Writing

    /// Saves a captured item. A repeat of something already in history moves that entry to the
    /// top instead of adding a duplicate.
    @discardableResult
    public func save(_ item: CapturedItem, now: Date = Date()) throws -> Entry {
        let hash = item.contentHash

        if let bumped = try dbQueue.write({ db -> Entry? in
            guard var existing = try Entry.filter(Entry.Columns.contentHash == hash).fetchOne(db) else { return nil }
            existing.lastUsedAt = now
            if let source = item.source {
                existing.sourceBundleID = source.bundleID
                existing.sourceName = source.name
            }
            try existing.update(db)
            return existing
        }) {
            return bumped
        }

        var entry = Entry(
            id: nil, kind: item.kind, text: item.plainText, ocrText: nil,
            sourceBundleID: item.source?.bundleID, sourceName: item.source?.name,
            createdAt: now, lastUsedAt: now, pinned: false, contentHash: hash,
            blobPath: nil, blobType: nil, thumbPath: nil
        )

        switch item.payload {
        case .image(let data, _):
            let paths = try blobs.writeImage(data, name: hash)
            entry.blobPath = paths.blob
            entry.blobType = "public.png"
            entry.thumbPath = paths.thumb
        case .richText(_, let data, let type):
            entry.blobPath = try blobs.write(data, name: hash, type: type)
            entry.blobType = type
        case .capture(_, let image):
            // The image is only a reference; a bad one shouldn't lose the text.
            if let image, let paths = try? blobs.writeImage(image, name: hash) {
                entry.blobPath = paths.blob
                entry.blobType = "public.png"
                entry.thumbPath = paths.thumb
            }
        case .table(let rows, let image):
            entry.blobPath = try blobs.write(Data(TableFormatter.html(rows).utf8), name: hash, type: "public.html")
            entry.blobType = "public.html"
            if let image { entry.thumbPath = try? blobs.writeThumbnail(image, name: hash) }
        case .text, .url, .files:
            break
        }

        do {
            return try dbQueue.write { db in
                try entry.insert(db)
                return entry
            }
        } catch {
            blobs.remove(entry.blobPath)
            blobs.remove(entry.thumbPath)
            throw error
        }
    }

    public func markUsed(id: Int64, now: Date = Date()) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE entry SET last_used_at = ? WHERE id = ?", arguments: [now, id])
        }
    }

    public func setPinned(_ pinned: Bool, id: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE entry SET pinned = ? WHERE id = ?", arguments: [pinned, id])
        }
    }

    public func setOCRText(_ text: String?, id: Int64) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE entry SET ocr_text = ? WHERE id = ?", arguments: [text, id])
        }
    }

    public func delete(id: Int64) throws {
        let removed = try dbQueue.write { db -> Entry? in
            guard let entry = try Entry.fetchOne(db, key: id) else { return nil }
            try entry.delete(db)
            return entry
        }
        if let removed { removeBlobs(of: [removed]) }
    }

    /// Deletes every unpinned entry.
    public func clearUnpinned() throws {
        let removed = try dbQueue.write { db -> [Entry] in
            let entries = try Entry.filter(Entry.Columns.pinned == false).fetchAll(db)
            try Entry.filter(Entry.Columns.pinned == false).deleteAll(db)
            return entries
        }
        removeBlobs(of: removed)
    }

    /// Applies the retention rules. Pinned entries are never pruned.
    /// - Returns: how many entries were removed.
    @discardableResult
    public func prune(olderThan cutoff: Date?, keepingAtMost maxCount: Int?) throws -> Int {
        let removed = try dbQueue.write { db -> [Entry] in
            var doomed: [Int64: Entry] = [:]
            let unpinned = Entry.filter(Entry.Columns.pinned == false)
            if let cutoff {
                for entry in try unpinned.filter(Entry.Columns.lastUsedAt < cutoff).fetchAll(db) {
                    doomed[entry.id!] = entry
                }
            }
            if let maxCount {
                let excess = try unpinned
                    .order(Entry.Columns.lastUsedAt.desc)
                    .limit(-1, offset: maxCount)
                    .fetchAll(db)
                for entry in excess { doomed[entry.id!] = entry }
            }
            guard !doomed.isEmpty else { return [] }
            try Entry.deleteAll(db, keys: Array(doomed.keys))
            return Array(doomed.values)
        }
        removeBlobs(of: removed)
        return removed.count
    }

    private func removeBlobs(of entries: [Entry]) {
        for entry in entries {
            blobs.remove(entry.blobPath)
            blobs.remove(entry.thumbPath)
        }
    }

    // MARK: Reading

    /// Entries matching a search, pinned first, then most recently used.
    /// Every word in `query` must match the start of a word in the text or OCR text.
    public func entries(matching query: String = "", filter: EntryFilter = .all, limit: Int = 200) throws -> [Entry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return try dbQueue.read { db in
            var request = Entry.all()
            if !trimmed.isEmpty {
                guard let pattern = FTS5Pattern(matchingAllPrefixesIn: trimmed) else { return [] }
                request = request.filter(
                    sql: "entry.id IN (SELECT rowid FROM entry_fts WHERE entry_fts MATCH ?)",
                    arguments: [pattern]
                )
            }
            switch filter {
            case .all:
                break
            case .text:
                request = request.filter(
                    [EntryKind.text, .richText, .table].map(\.rawValue).contains(Entry.Columns.kind)
                )
            case .images:
                request = request.filter(Entry.Columns.kind == EntryKind.image.rawValue)
            case .links:
                request = request.filter(Entry.Columns.kind == EntryKind.url.rawValue)
            case .pinned:
                request = request.filter(Entry.Columns.pinned == true)
            }
            return try request
                .order(Entry.Columns.pinned.desc, Entry.Columns.lastUsedAt.desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// Most recently used entries, ignoring pins.
    public func recent(limit: Int) throws -> [Entry] {
        try dbQueue.read { db in
            try Entry.order(Entry.Columns.lastUsedAt.desc).limit(limit).fetchAll(db)
        }
    }

    /// Image entries that haven't been through OCR yet, newest first. Entries that were
    /// read but had no text store an empty string, so they aren't returned again.
    public func imagesNeedingOCR(limit: Int) throws -> [Entry] {
        try dbQueue.read { db in
            try Entry
                .filter(Entry.Columns.kind == EntryKind.image.rawValue && Entry.Columns.ocrText == nil)
                .order(Entry.Columns.lastUsedAt.desc)
                .limit(limit)
                .fetchAll(db)
        }
    }

    public func entry(id: Int64) throws -> Entry? {
        try dbQueue.read { db in try Entry.fetchOne(db, key: id) }
    }

    public func count() throws -> Int {
        try dbQueue.read { db in try Entry.fetchCount(db) }
    }
}
