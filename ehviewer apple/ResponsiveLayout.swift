//
//  ResponsiveLayout.swift
//  ehviewer apple
//
//  Gallery list and preview grid columns: Android's AutoStaggeredGridLayoutManager span
//  counts, from the window's metrics (EhWindowMetrics).
//

import SwiftUI
import EhSettings

nonisolated struct GalleryGridMetrics: Equatable, Sendable {
    let columns: Int
    let inset: CGFloat
    let spacing: CGFloat
    let verticalPadding: CGFloat

    static let legacy = Self(columns: 2, inset: EhSpacing.page, spacing: 10, verticalPadding: 6)

    /// GalleryAdapter TYPE_GRID: `gallery_grid_margin_h` at the sides, STRATEGY_SUITABLE_SIZE
    /// columns of the thumb size setting's width.
    static func android(paneWidth: CGFloat, window: EhWindowMetrics, displayScale: CGFloat, thumbnailSize: Int) -> Self {
        let inset = window.galleryListMarginH
        let target = thumbnailTarget(thumbnailSize)
        let availablePixels = max(0, Int(paneWidth * displayScale) - 2 * Int(inset * displayScale))
        let targetPixels = max(1, Int(target * displayScale))
        return Self(columns: thumbnailColumns(availablePixels: availablePixels, targetPixels: targetPixels),
                    inset: inset, spacing: 4, verticalPadding: 2)
    }

    static func thumbnailTarget(_ size: Int) -> CGFloat {
        size == 0 ? 80 : size == 2 ? 160 : 120
    }

    static func thumbnailColumns(availablePixels: Int, targetPixels: Int) -> Int {
        let lower = availablePixels / targetPixels
        guard lower > 0 else { return 1 }
        let upper = lower + 1
        // Compare adjacent integer pixel widths. Fractional widths or Double
        // change the winner at some Android thresholds.
        let lowerError = abs(1 - Float(availablePixels / lower) / Float(targetPixels))
        let upperError = abs(1 - Float(availablePixels / upper) / Float(targetPixels))
        return lowerError < upperError ? lower : upper
    }
}

/// Gallery lists use Android’s detail-card minimum width, not thumbnail rounding:
/// GalleryAdapter TYPE_LIST, STRATEGY_MIN_SIZE columns of `gallery_list_column_width_long`
/// (480) or `_short` (320) after `gallery_list_margin_h` at both sides, `gallery_list_interval`
/// between cards. The gallery list, Favorites, History and Downloads share it.
nonisolated struct GalleryDetailGridMetrics: Equatable, Sendable {
    let columns: Int
    let inset: CGFloat
    let spacing: CGFloat

    init(paneWidth: CGFloat, window: EhWindowMetrics, scale: CGFloat, detailSize: Int) {
        inset = window.galleryListMarginH
        spacing = window.galleryListInterval
        let target: CGFloat = detailSize == 1 ? 320 : 480
        columns = max(1, (Int(max(0, paneWidth) * scale) - 2 * Int(inset * scale)) / max(1, Int(target * scale)))
    }
}

/// Android uses two distinct measurements for its two preview grids.
nonisolated enum GalleryPreviewGridSurface {
    case detail, full

    static let artworkAspect: CGFloat = 0.667

    func inset(window: EhWindowMetrics) -> CGFloat {
        switch self {
        case .detail: window.keylineMargin
        case .full: 4
        }
    }

    var spacing: CGFloat { self == .detail ? 8 : 4 }

    func columns(paneWidth: CGFloat, window: EhWindowMetrics, scale: CGFloat, thumbnailSize: Int) -> Int {
        let insetPixels = Int(inset(window: window) * scale)
        // Full-preview item decoration has 2 dp per item edge and 2 dp of
        // RecyclerView padding per side. Only the latter affects span count.
        let layoutInset = self == .full ? insetPixels - insetPixels / 2 : insetPixels
        let available = max(0, Int(paneWidth * scale) - 2 * layoutInset)
        let target = max(1, Int(GalleryGridMetrics.thumbnailTarget(thumbnailSize) * scale))
        switch self {
        case .detail: return Self.detailColumns(availablePixels: available, targetPixels: target)
        case .full: return GalleryGridMetrics.thumbnailColumns(availablePixels: available, targetPixels: target)
        }
    }

    static func detailColumns(availablePixels: Int, targetPixels: Int) -> Int {
        let lower = availablePixels / targetPixels
        guard lower > 0 else { return 1 }
        let upper = lower + 1
        let lowerError = abs(availablePixels - lower * targetPixels) * upper
        let upperError = abs(availablePixels - upper * targetPixels) * lower
        return lowerError < upperError ? lower : upper
    }

    static func usesCenterCrop(_ size: CGSize) -> Bool {
        size.height > 0 && size.width > size.height * 0.5 && size.width < size.height * 0.8
    }

    static func artworkMode(_ size: CGSize) -> ContentMode {
        usesCenterCrop(size) ? .fill : .fit
    }
}

struct GalleryPreviewTileGrid<Content: View>: View {
    let surface: GalleryPreviewGridSurface
    let content: Content
    @Environment(\.displayScale) private var scale
    @Environment(\.ehWindowMetrics) private var window
    @State private var measuredWidth: CGFloat = 0

    init(surface: GalleryPreviewGridSurface, @ViewBuilder content: () -> Content) {
        self.surface = surface
        self.content = content()
    }

    var body: some View {
        let width = measuredWidth > 0 ? measuredWidth : window.width
        let count = surface.columns(paneWidth: width, window: window, scale: scale,
                                    thumbnailSize: AppSettings.shared.thumbSize)
        let items = Array(repeating: GridItem(.flexible(minimum: 1), spacing: surface.spacing), count: count)
        LazyVGrid(columns: items, spacing: surface.spacing) { content }
            .scrollTargetLayout(isEnabled: surface == .full)
            .padding(.horizontal, surface.inset(window: window))
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                measuredWidth = width
            }
    }
}
