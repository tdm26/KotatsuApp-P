import Photos
import UIKit

/// Lets go of the pictures of pages that were scrolled past. The reader's lists keep everything they have shown, and a
/// long webtoon chapter can then need more memory than iOS gives an app, which closes it without a word.
@MainActor
final class PageKeeper {
    private var away: [(page: Int, bytes: Int, release: () -> Void)] = []
    /// What the pages off the screen may take together, so going back a few is instant.
    let limit: Int

    init(limit: Int = 200_000_000) { self.limit = limit }

    /// The page is off the screen. Its picture goes when those of later ones need the room.
    func left(_ page: Int, bytes: Int, release: @escaping () -> Void) {
        returned(page)
        away.append((page, bytes, release))
        var total = away.reduce(0) { $0 + $1.bytes }
        while total > limit, !away.isEmpty {
            let oldest = away.removeFirst()
            total -= oldest.bytes
            oldest.release()
        }
    }

    func returned(_ page: Int) { away.removeAll { $0.page == page } }

    func reset() { away = [] }
}

/// Saves a picture to Photos and says whether that worked.
enum PhotoSaver {
    static func save(_ image: UIImage) async -> Bool {
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return false }
        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { isSaved, _ in
                continuation.resume(returning: isSaved)
            }
        }
    }
}
