import ClipWhippetCore
import Foundation
import ImageIO

/// Reads the text in copied images, one at a time at low priority, so it becomes searchable
/// (F6). Works newest first, and also catches up on older images that were never read.
@MainActor
final class AutoOCRQueue {
    private unowned let model: AppModel
    private var isRunning = false

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        guard model.settings.autoOCR, !isRunning else { return }
        isRunning = true
        let store = model.store
        Task.detached(priority: .utility) { [weak self] in
            while true {
                let (enabled, languages) = await MainActor.run { () -> (Bool, [String]) in
                    guard let self else { return (false, []) }
                    return (self.model.settings.autoOCR, self.model.settings.ocrLanguages)
                }
                guard enabled,
                      let entry = (try? store.imagesNeedingOCR(limit: 1))?.first,
                      let id = entry.id else { break }

                var text = ""
                if let path = entry.blobPath,
                   let source = CGImageSourceCreateWithURL(store.blobs.url(for: path) as CFURL, nil),
                   let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    text = (try? await OCRService.recognizeText(in: image, languages: languages)) ?? ""
                }
                // An empty string marks the image as done, so it isn't read again.
                do {
                    try store.setOCRText(text.trimmingCharacters(in: .whitespacesAndNewlines), id: id)
                } catch {
                    break // Don't spin on an entry that can't be updated.
                }
                if !text.isEmpty {
                    await MainActor.run { self?.model.didChange() }
                }
            }
            await MainActor.run { self?.isRunning = false }
        }
    }
}
