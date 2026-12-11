import Foundation

/// The torrent list or archive download sheet opened from the detail's action row.
enum GalleryResourceRoute: Identifiable {
    case torrent(gid: Int64, token: String, url: String?)
    case archive(gid: Int64, token: String, url: String, purpose: ArchiveDownloadView.Purpose)

    var id: String {
        switch self {
        case .torrent(let gid, _, _): return "\(gid)-torrent"
        case .archive(let gid, _, _, let purpose): return "\(gid)-\(purpose.rawValue)"
        }
    }
}
