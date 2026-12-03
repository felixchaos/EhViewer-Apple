import SwiftUI
import EhModels

#if os(iOS)
/// Sits in the page's only ScrollView. The full content has a stable frame,
/// but only covers in and just beyond the viewport get a SwiftUI view.
struct GalleryWaterfallView<Card: View>: View {
    let galleries: [GalleryInfo]
    let thumbnailSize: Int
    @ViewBuilder var card: (GalleryInfo, CGSize) -> Card

    @Environment(\.galleryViewportSize) private var window
    @Environment(\.displayScale) private var scale
    @Environment(\.layoutDirection) private var direction
    @State private var viewportSize: CGSize = .zero
    @State private var plan: GalleryWaterfallGeometry?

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
        let viewport = window ?? viewportSize
        let metrics = GalleryGridMetrics.android(paneWidth: viewportSize.width, viewport: viewport,
                                                  displayScale: scale, thumbnailSize: thumbnailSize)
        return Input(width: max(0, Int(viewportSize.width * scale) - 2 * Int(metrics.inset * scale)),
                     columns: metrics.columns, edge: Int(metrics.verticalPadding * scale),
                     rtl: direction == .rightToLeft,
                     cards: galleries.map { CardSize(gid: $0.gid, width: $0.thumbWidth, height: $0.thumbHeight) })
    }

    var body: some View {
        let inset = GalleryGridMetrics.android(paneWidth: viewportSize.width,
                viewport: window ?? viewportSize,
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
            .onGeometryChange(for: CGSize.self) { geometry in
                let height = geometry.bounds(of: .scrollView(axis: .vertical))?.height ?? 0
                return CGSize(width: geometry.size.width, height: height)
            } action: { value in
                guard value.width > 0, value.height > 0 else { return }
                viewportSize = value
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
                plan = updated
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
    private static var bucketSize: CGFloat { 96 }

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
            let top = geometry.frame(in: .scrollView(axis: .vertical)).minY
            return top.isFinite ? Int(floor(-top / 96)) : 0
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
