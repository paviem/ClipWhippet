import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Stores image and rich-text data as files next to the database.
/// Paths handed out are relative to `root`, so the whole folder can move.
public struct BlobStore: Sendable {
    public let root: URL
    static let blobsFolder = "blobs"
    static let thumbsFolder = "thumbs"
    public static let thumbnailMaxPixels = 256

    public init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent(Self.blobsFolder), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent(Self.thumbsFolder), withIntermediateDirectories: true)
    }

    public func url(for relativePath: String) -> URL {
        root.appendingPathComponent(relativePath)
    }

    public func data(at relativePath: String) -> Data? {
        try? Data(contentsOf: url(for: relativePath))
    }

    /// Writes raw data under `blobs/` and returns its relative path.
    public func write(_ data: Data, name: String, type: String) throws -> String {
        let ext = UTType(type)?.preferredFilenameExtension ?? "bin"
        let relative = "\(Self.blobsFolder)/\(name).\(ext)"
        try data.write(to: url(for: relative), options: .atomic)
        return relative
    }

    /// Saves an image as PNG (converting TIFF and other formats, which are often far larger)
    /// and writes a thumbnail. Returns the relative paths of both.
    public func writeImage(_ data: Data, name: String) throws -> (blob: String, thumb: String?) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw BlobError.unreadableImage
        }

        let blob = "\(Self.blobsFolder)/\(name).png"
        if CGImageSourceGetType(source) as String? == UTType.png.identifier {
            try data.write(to: url(for: blob), options: .atomic)
        } else {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw BlobError.unreadableImage
            }
            try writePNG(image, to: url(for: blob))
        }

        return (blob, try writeThumbnail(source, name: name))
    }

    /// Writes only a thumbnail of an image. Returns its relative path.
    public func writeThumbnail(_ data: Data, name: String) throws -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { throw BlobError.unreadableImage }
        return try writeThumbnail(source, name: name)
    }

    private func writeThumbnail(_ source: CGImageSource, name: String) throws -> String? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Self.thumbnailMaxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let relative = "\(Self.thumbsFolder)/\(name).png"
        try writePNG(image, to: url(for: relative))
        return relative
    }

    public func remove(_ relativePath: String?) {
        guard let relativePath else { return }
        try? FileManager.default.removeItem(at: url(for: relativePath))
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw BlobError.writeFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw BlobError.writeFailed }
    }
}

public enum BlobError: Error {
    case unreadableImage
    case writeFailed
}
