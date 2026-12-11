import SwiftUI

struct GalleryResourceActions: View {
    let shareURL: URL?
    let torrentCount: Int
    let showTorrents: () -> Void
    let showArchive: (ArchiveDownloadView.Purpose) -> Void

    var body: some View {
        HStack(spacing: 0) {
            if let shareURL {
                ShareLink(item: shareURL, preview: SharePreview("画廊链接")) {
                    label("分享", symbol: "square.and.arrow.up")
                }
                .accessibilityIdentifier("gallery-detail-share")
            }
            Button(action: showTorrents) {
                label("种子 (\(torrentCount))", symbol: "arrow.down.doc")
            }
            .accessibilityIdentifier("gallery-detail-torrents")
            Button { showArchive(.archive) } label: {
                label("归档下载", symbol: "archivebox")
            }
            .accessibilityIdentifier("gallery-detail-archive")
            Button { showArchive(.hath) } label: {
                label("H@H", symbol: "desktopcomputer")
            }
            .accessibilityIdentifier("gallery-detail-hath")
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, EhSpacing.page)
    }

    private func label(_ title: String, symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .accessibilityHidden(true)
            Text(title)
                .font(EhFont.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(EhColor.textPrimary)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }
}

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
