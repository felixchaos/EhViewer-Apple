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
/// The window's reader layer. Android starts GalleryActivity over whatever is on screen; here
/// every entry point hands its launch to the shell, which draws the reader over the workspace
/// (`MainTabView`), and the page that asked stays mounted underneath.
///
/// It is not a full-screen cover. Measured on iPadOS 17.7: after any trait change (opening,
/// the app switcher) the cover's hosting view found its preferences changed on every layout
/// pass, set its presentation background again and asked for the next pass, some 370 times a
/// second, until the reader's share-sheet and file-export presentations were taken out. The
/// shell's own hosting view has no presentation options to apply.
@MainActor @Observable
final class ReaderLayer {
    struct Entry: Identifiable {
        let launch: ReaderLaunch
        fileprivate let onClose: () -> Void
        var id: UUID { launch.id }
    }

    private(set) var current: Entry?

    /// A new launch replaces whatever the reader shows.
    func open(_ launch: ReaderLaunch, onClose: @escaping () -> Void = {}) {
        guard current?.id != launch.id else { return }
        let replaced = current
        current = Entry(launch: launch, onClose: onClose)
        replaced?.onClose()
    }

    /// A launch that was closed or replaced already is ignored.
    func close(_ id: UUID) {
        guard let entry = current, entry.id == id else { return }
        current = nil
        entry.onClose()
    }
}

private struct ReaderLayerKey: EnvironmentKey {
    static let defaultValue: ReaderLayer? = nil
}

extension EnvironmentValues {
    /// The shell's reader layer, for every page it shows.
    var ehReaderLayer: ReaderLayer? {
        get { self[ReaderLayerKey.self] }
        set { self[ReaderLayerKey.self] = newValue }
    }
}

/// Shows a page's launch in the window's reader layer, and clears it when the reader closes.
private struct ReaderLayerLaunch: ViewModifier {
    @Binding var launch: ReaderLaunch?
    let onDismiss: (() -> Void)?
    @Environment(\.ehReaderLayer) private var layer

    func body(content: Content) -> some View {
        content
            .onChange(of: launch?.id, initial: true) { closed, _ in
                guard let launch else {
                    // The page cleared its launch itself.
                    if let closed { layer?.close(closed) }
                    return
                }
                assert(layer != nil, "a reader launch outside the shell has no layer to open in")
                let owner = $launch
                let id = launch.id
                layer?.open(launch) {
                    if owner.wrappedValue?.id == id { owner.wrappedValue = nil }
                    onDismiss?()
                }
            }
            // The reader belongs to the page that opened it, as a presentation does.
            .onDisappear { if let id = launch?.id { layer?.close(id) } }
    }
}
#endif

extension View {
    /// One adapter for reader entry points: the shell's reader layer on iOS, a sheet on macOS.
    func ehReaderModal(_ launch: Binding<ReaderLaunch?>, onDismiss: (() -> Void)? = nil) -> some View {
        #if os(iOS)
        modifier(ReaderLayerLaunch(launch: launch, onDismiss: onDismiss))
        #else
        sheet(item: launch, onDismiss: onDismiss) { item in
            item.reader().frame(minWidth: 800, minHeight: 600)
        }
        #endif
    }
}
