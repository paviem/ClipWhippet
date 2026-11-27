import AppKit
import ClipWhippetCore

/// The first text recognition after ClipWhippet is installed or updated can take a minute
/// while macOS prepares Vision's models for this build. Later launches take well under a
/// second. To keep the user's first capture fast, run one small recognition in the
/// background on the first launch of each build, and skip it otherwise so idle memory stays low.
@MainActor
enum OCRWarmup {
    private static let defaultsKey = "ocrWarmedBuild"

    static func runIfNeeded(after delay: Duration = .seconds(5)) {
        let build = buildIdentity
        guard UserDefaults.standard.string(forKey: defaultsKey) != build else { return }
        guard let image = sampleImage() else { return }

        Task.detached(priority: .utility) {
            try? await Task.sleep(for: delay)
            let started = ContinuousClock.now
            let text = (try? await OCRService.recognizeText(in: image)) ?? ""
            let elapsed = ContinuousClock.now - started
            await MainActor.run {
                if !text.isEmpty { UserDefaults.standard.set(build, forKey: defaultsKey) }
                CaptureController.log("OCR warm-up for \(build) took \(elapsed), read \(text.count) characters")
            }
        }
    }

    /// Version plus the executable's modification date, so each new build counts as new.
    private static var buildIdentity: String {
        let info = Bundle.main.infoDictionary
        let version = "\(info?["CFBundleShortVersionString"] ?? "?")(\(info?["CFBundleVersion"] ?? "?"))"
        let modified = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .map { String(Int($0.timeIntervalSince1970)) } ?? "?"
        return "\(version)-\(modified)"
    }

    private static func sampleImage() -> CGImage? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 96, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 480, height: 96).fill()
        ("Warming up text recognition" as NSString).draw(at: NSPoint(x: 20, y: 30), withAttributes: [
            .font: NSFont.systemFont(ofSize: 28),
            .foregroundColor: NSColor.black,
        ])
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }
}
