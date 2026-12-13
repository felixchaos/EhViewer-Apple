import EhModels
import SwiftUI

/// A selected grid batch is immutable launch data, not first-batch geometry.
struct ReaderPreviewHandoff {
    struct Batch {
        let index: Int
        let previews: PreviewSet
    }

    let scope: GalleryDetailScope
    let selectedPosition: Int
    let batch: Batch?
}

/// The entry point chooses resume or an exact preview page. Image source
/// resolution, clamping and persisted progress remain owned by the reader.
nonisolated struct ReaderLaunch: Identifiable {
    enum Position: Equatable {
        case resume
        case page(Int)

        var initialPage: Int? {
            switch self {
            case .resume: nil
            case .page(let index): index
            }
        }
    }

    let id = UUID()
    let gid: Int64
    let token: String
    let pages: Int
    let previewSet: PreviewSet?
    let previewHandoff: ReaderPreviewHandoff?
    let position: Position
    var galleryHint: GalleryInfo? = nil

    init(gid: Int64, token: String, pages: Int, previewSet: PreviewSet? = nil,
         previewHandoff: ReaderPreviewHandoff? = nil, position: Position = .resume) {
        self.gid = gid
        self.token = token
        self.pages = pages
        self.previewSet = previewSet
        self.previewHandoff = previewHandoff
        self.position = position
    }

    init(gallery: GalleryInfo) {
        self.init(gid: gallery.gid, token: gallery.token, pages: gallery.pages)
        galleryHint = gallery
    }

    @MainActor func reader(onRequestClose: (() -> Void)? = nil) -> some View {
        ImageReaderView(gid: gid, token: token, pages: pages, previewSet: previewSet,
                        previewHandoff: previewHandoff,
                        initialPage: position.initialPage, galleryHint: galleryHint,
                        onRequestClose: onRequestClose)
            .id(id)
    }
}

#if os(iOS)
/// The cover's clear background. Temporary, with `EhReaderBisect`: one of its stages draws the
/// cover opaque instead, with the same modifier so that the reader under it stays the same view.
private struct ReaderCoverBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.presentationBackground(EhReaderBisect.shared.has(.coverBackground) ? Color.clear : Color.black)
    }
}
#endif

extension View {
    /// One modal adapter for reader entry points. The app-shell overlay and
    /// macOS detail push use the same launch payload without changing routes.
    func ehReaderModal(_ launch: Binding<ReaderLaunch?>, onDismiss: (() -> Void)? = nil) -> some View {
        #if os(iOS)
        fullScreenCover(item: launch, onDismiss: onDismiss) { item in
            item.reader().modifier(ReaderCoverBackground())
        }
        #else
        sheet(item: launch, onDismiss: onDismiss) { item in
            item.reader().frame(minWidth: 800, minHeight: 600)
        }
        #endif
    }
}
