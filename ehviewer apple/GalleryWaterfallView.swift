import SwiftUI
import EhModels
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// Sits in the page's only ScrollView. The full content has a stable frame,
/// but only covers in and just beyond the viewport get a SwiftUI view.
struct GalleryWaterfallView<Card: View>: View {
    let galleries: [GalleryInfo]
    let thumbnailSize: Int
    @ViewBuilder var card: (GalleryInfo, CGSize) -> Card

    @Environment(\.ehWindowMetrics) private var window
    @Environment(\.displayScale) private var scale
    @Environment(\.layoutDirection) private var direction
    @State private var viewportSize: CGSize = .zero
    @State private var plan: GalleryWaterfallGeometry?
    @State private var lastGeometry = GeometryHistory()
    @State private var pendingRestore: WaterfallAnchorRestore?

    nonisolated private struct ViewportSample: Equatable, Sendable {
        let size: CGSize
        let gridTop: CGFloat
    }

    // Mutable bookkeeping only; ordinary scrolling does not rebuild the plan.
    private final class GeometryHistory {
        var latest: ViewportSample?
        var beforeWidthChange: ViewportSample?
        var retained: (gid: Int64, screenY: CGFloat, gridTop: CGFloat)?
        var lastReflowTime: TimeInterval = -.infinity
    }

    private struct CardSize: Equatable {
        let gid: Int64
        let width: Int
        let height: Int
    }

    private struct Input: Equatable {
        let width: Int
        let columns: Int
        let edge: Int
        let rtl: Bool
        let cards: [CardSize]
    }

    private var input: Input {
        let metrics = GalleryGridMetrics.android(paneWidth: viewportSize.width, window: window,
                                                  displayScale: scale, thumbnailSize: thumbnailSize)
        return Input(width: max(0, Int(viewportSize.width * scale) - 2 * Int(metrics.inset * scale)),
                     columns: metrics.columns, edge: Int(metrics.verticalPadding * scale),
                     rtl: direction == .rightToLeft,
                     cards: galleries.map { CardSize(gid: $0.gid, width: $0.thumbWidth, height: $0.thumbHeight) })
    }

    var body: some View {
        let inset = GalleryGridMetrics.android(paneWidth: viewportSize.width,
                window: window,
                displayScale: scale, thumbnailSize: thumbnailSize).inset
        Color.clear
            .frame(height: max(1, CGFloat(plan?.contentHeight ?? 0) / scale))
            .frame(maxWidth: .infinity)
            .overlay {
                if let plan {
                    GalleryWaterfallViewport(galleries: galleries, plan: plan, viewportSize: viewportSize,
                                             inset: inset, scale: scale, card: card)
                }
            }
            .background(alignment: .topLeading) {
                if let pendingRestore {
                    WaterfallScrollAnchorProbe(request: pendingRestore)
                        .frame(maxWidth: .infinity)
                        .frame(height: 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: ViewportSample.self) { geometry in
                let scroll: NamedCoordinateSpace = .scrollView(axis: .vertical)
                let top = geometry.frame(in: scroll).minY
                return ViewportSample(
                    size: CGSize(width: geometry.size.width, height: geometry.bounds(of: scroll)?.height ?? 0),
                    gridTop: top
                )
            } action: { value in
                guard value.size.width > 0, value.size.height > 0, value.gridTop.isFinite else { return }
                if abs(value.size.width - viewportSize.width) >= 1 {
                    lastGeometry.beforeWidthChange = lastGeometry.latest
                }
                lastGeometry.latest = value
                if value.size != viewportSize { viewportSize = value.size }
            }
            .onChange(of: input, initial: true) { old, new in
                guard new.width > 0 else { return }
                let canAppend = old.width == new.width && old.columns == new.columns &&
                                old.edge == new.edge && old.rtl == new.rtl &&
                                plan?.count == old.cards.count &&
                                new.cards.starts(with: old.cards)
                var updated = (canAppend ? plan : nil) ?? GalleryWaterfallGeometry(
                    usableWidth: new.width, columnCount: new.columns, edge: new.edge, rightToLeft: new.rtl
                )
                for entry in new.cards.dropFirst(canAppend ? old.cards.count : 0) {
                    updated.append(width: entry.width, height: entry.height)
                }
                let reflowed = old.width != new.width || old.columns != new.columns || old.rtl != new.rtl
                if reflowed, old.cards == new.cards, let plan,
                   let sample = lastGeometry.beforeWidthChange ?? lastGeometry.latest,
                   sample.gridTop < -16,
                   let anchor = reflowAnchor(in: plan, cards: old.cards, sample: sample),
                   let replacement = updated.placement(at: anchor.item) {
                    let gridY = replacement.frame.minY / scale - anchor.screenY
                    lastGeometry.retained = (new.cards[anchor.item].gid, anchor.screenY, -gridY)
                    lastGeometry.lastReflowTime = CACurrentMediaTime()
                    pendingRestore = WaterfallAnchorRestore(gridY: gridY, expectedPaneWidth: viewportSize.width)
                } else if old.cards != new.cards && !canAppend {
                    lastGeometry.retained = nil
                    pendingRestore = nil
                }
                lastGeometry.beforeWidthChange = nil
                plan = updated
            }
    }

    private func reflowAnchor(in plan: GalleryWaterfallGeometry, cards: [CardSize],
                              sample: ViewportSample) -> (item: Int, screenY: CGFloat)? {
        // Animated rotation can measure many intermediate widths before the
        // scroll correction runs. Keep the first visible gallery across them.
        let transitionsOverlap = CACurrentMediaTime() - lastGeometry.lastReflowTime < 0.45
        if let retained = lastGeometry.retained,
           transitionsOverlap || abs(retained.gridTop - sample.gridTop) < 12,
           let index = cards.firstIndex(where: { $0.gid == retained.gid }) {
            return (index, retained.screenY)
        }
        let top = -sample.gridTop * scale
        let visible = plan.placements(in: CGRect(x: 0, y: top, width: sample.size.width * scale,
                                                  height: sample.size.height * scale))
        // Prefer a cover that starts in the viewport (then the leading item
        // on a tie). The offset is relative to the scrolling pane, not chrome.
        let anchor = visible.filter { $0.frame.minY >= top + scale }.min { a, b in
            a.frame.minY == b.frame.minY ? a.item < b.item : a.frame.minY < b.frame.minY
        } ?? visible.first
        return anchor.map { ($0.item, $0.frame.minY / scale + sample.gridTop) }
    }
}

private struct WaterfallAnchorRestore: Equatable {
    let id = UUID()
    let gridY: CGFloat
    let expectedPaneWidth: CGFloat
}

/// Set only a one-shot offset on the grid's own enclosing scroll view after
/// its new bounds are laid out. No delegates, gestures or global lookup.
private struct WaterfallScrollAnchorProbe: UIViewRepresentable {
    let request: WaterfallAnchorRestore

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.schedule(request) }

    final class Probe: UIView {
        private var latest: UUID?
        private var finished: UUID?

        func schedule(_ request: WaterfallAnchorRestore) {
            guard latest != request.id else { return }
            latest = request.id
            apply(request, attempts: 6, delay: .milliseconds(100))
        }

        private func apply(_ request: WaterfallAnchorRestore, attempts: Int, delay: DispatchTimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, latest == request.id, finished != request.id else { return }
                var ancestor = superview
                while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
                guard let scroll = ancestor as? UIScrollView, scroll.window != nil,
                      abs(bounds.width - request.expectedPaneWidth) < 3 else {
                    if attempts > 1 { apply(request, attempts: attempts - 1, delay: .milliseconds(16)) }
                    return
                }
                guard !scroll.isTracking, !scroll.isDragging else { return }
                scroll.layoutIfNeeded()
                let minimum = -scroll.adjustedContentInset.top
                let maximum = max(minimum, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
                let point = convert(CGPoint.zero, to: scroll)
                // The anchor's screen Y was measured in `.scrollView` space, which starts at the
                // content's inset top (safe area and the SearchBar's content margin), while the
                // offset counts from the bounds' top; the inset differs between orientations.
                let offset = min(maximum, max(minimum, point.y + request.gridY - scroll.adjustedContentInset.top))
                finished = request.id
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: offset), animated: false)
            }
        }
    }
}

/// Scrolling updates only this lightweight window. The parent never
/// re-enumerates the complete gallery list on a scroll bucket change.
private struct GalleryWaterfallViewport<Card: View>: View {
    let galleries: [GalleryInfo]
    let plan: GalleryWaterfallGeometry
    let viewportSize: CGSize
    let inset: CGFloat
    let scale: CGFloat
    let card: (GalleryInfo, CGSize) -> Card
    @State private var bucket = 0
    nonisolated private static var bucketSize: CGFloat { 96 }

    private struct VisibleCard: Identifiable {
        let gallery: GalleryInfo
        let frame: CGRect
        var id: Int64 { gallery.gid }
    }

    private var visibleCards: [VisibleCard] {
        let viewportTop = CGFloat(bucket) * Self.bucketSize
        let rendered = CGRect(x: 0, y: (viewportTop - Self.bucketSize) * scale, width: viewportSize.width * scale,
                              height: (viewportSize.height + 3 * Self.bucketSize) * scale)
        return plan.placements(in: rendered).compactMap { item in
            guard galleries.indices.contains(item.item) else { return nil }
            let frame = item.frame
            return VisibleCard(gallery: galleries[item.item],
                               frame: CGRect(x: frame.minX / scale, y: frame.minY / scale,
                                             width: frame.width / scale, height: frame.height / scale))
        }
    }

    var body: some View {
        Color.clear.overlay {
            ZStack {
                ForEach(visibleCards) { entry in
                    card(entry.gallery, entry.frame.size)
                        .position(x: inset + entry.frame.midX, y: entry.frame.midY)
                }
            }
        }
        .onGeometryChange(for: Int.self) { geometry in
            let scroll: NamedCoordinateSpace = .scrollView(axis: .vertical)
            let top = geometry.frame(in: scroll).minY
            guard top.isFinite else { return 0 }
            // The window follows the scroll offset within the grid's own range. A rubber-band
            // pull past either end shows no new covers (RecyclerView lays out nothing for its
            // edge effect); following it would drop the covers at the far edge and build them
            // again on the way back.
            let visibleHeight = geometry.bounds(of: scroll)?.height ?? 0
            let offset = min(max(0, -top), max(0, geometry.size.height - visibleHeight))
            return Int(floor(offset / Self.bucketSize))
        } action: { value in
            bucket = value
        }
    }
}
#endif

struct GalleryWaterfallCover: View {
    let gallery: GalleryInfo
    let size: CGSize

    var body: some View {
        EhCoverThumbnail(url: gallery.thumb, size: size, cornerRadius: 2)
            .overlay(alignment: .topTrailing) {
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 32, y: 0))
                    path.addLine(to: CGPoint(x: 32, y: 24))
                    path.closeSubpath()
                }
                .fill(gallery.category.color)
                .frame(width: 32, height: 24)
                .overlay(alignment: .topTrailing) {
                    if let language = gallery.simpleLanguage {
                        Text(language)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.trailing, 2)
                    }
                }
                .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

#if os(iOS)
struct GalleryWaterfallPagination: View {
    let pageEnd: Int64?
    let load: @MainActor () async -> Void
    @State private var nearViewport = false

    var body: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding()
            .onGeometryChange(for: Bool.self) { geometry in
                let space: NamedCoordinateSpace = .scrollView(axis: .vertical)
                guard let bounds = geometry.bounds(of: space) else { return false }
                let frame = geometry.frame(in: space)
                return frame.minY < bounds.height + 100 && frame.maxY >= 0
            } action: { value in
                nearViewport = value
            }
            .task(id: nearViewport ? pageEnd : nil) {
                guard nearViewport, pageEnd != nil else { return }
                await load()
            }
    }
}
#endif
