import Foundation
import Observation
import EhModels

/// One mailbox per RootView window. Accepted links wait behind an inline
/// workspace overlay and cannot be consumed by another window.
@MainActor @Observable
final class WindowClipboardInbox {
    struct Request: Equatable {
        let id = UUID()
        let gallery: GalleryInfo
    }

    private(set) var pending: Request?

    func submit(_ gallery: GalleryInfo) { pending = Request(gallery: gallery) }

    func take(_ id: UUID) -> GalleryInfo? {
        guard let pending, pending.id == id else { return nil }
        self.pending = nil
        return pending.gallery
    }

    func clear() { pending = nil }
}

enum ClipboardGalleryLink {
    static func parse(in content: String) -> GalleryInfo? {
        let pattern = #"https?://(e-hentai|exhentai)\.org/g/(\d+)/([0-9a-f]{10})(?![a-zA-Z0-9_-])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
              let gidRange = Range(match.range(at: 2), in: content),
              let tokenRange = Range(match.range(at: 3), in: content),
              let gid = Int64(content[gidRange]), gid > 0 else { return nil }
        return GalleryInfo(gid: gid, token: String(content[tokenRange]))
    }
}
