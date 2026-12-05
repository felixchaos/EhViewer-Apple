//
//  ResponsiveLayout.swift
//  ehviewer apple
//
//  响应式布局工具 - 支持多平台动态尺寸计算
//

import SwiftUI
import EhSettings

/// 响应式布局配置
struct ResponsiveLayout {
    let horizontalSizeClass: UserInterfaceSizeClass?
    let width: CGFloat
    let height: CGFloat

    init(size: CGSize, horizontalSizeClass: UserInterfaceSizeClass? = nil) {
        self.width = size.width
        self.height = size.height
        self.horizontalSizeClass = horizontalSizeClass
    }

    // Leave at least 520pt for the main navigation/content stack.
    static let tabSidebarWidth: CGFloat = 176

    static func usesTabSidebar(width: CGFloat) -> Bool {
        width >= tabSidebarWidth + 520
    }

    static func quickSearchDrawerWidth(in availableWidth: CGFloat) -> CGFloat {
        min(280, max(0, availableWidth - 24))
    }

    // MARK: - 设备类型判断

    var isCompact: Bool {
        #if os(iOS)
        return horizontalSizeClass == .compact
        #else
        return width < 600
        #endif
    }

    var isRegular: Bool {
        !isCompact
    }

    var isLargeScreen: Bool {
        width >= 768
    }

    var isExtraLargeScreen: Bool {
        width >= 1024
    }

    // MARK: - 画廊列表缩略图尺寸

    var galleryThumbnailSize: CGSize {
        let baseWidth: CGFloat = 76
        let baseHeight: CGFloat = 106
        let aspectRatio = baseHeight / baseWidth

        let scaledWidth: CGFloat
        if isExtraLargeScreen {
            scaledWidth = baseWidth * 1.3  // macOS/iPad Pro: 98.8
        } else if isLargeScreen {
            scaledWidth = baseWidth * 1.15 // iPad: 87.4
        } else {
            scaledWidth = baseWidth        // iPhone: 76
        }

        return CGSize(width: scaledWidth, height: scaledWidth * aspectRatio)
    }

    // MARK: - 画廊详情封面尺寸

    var galleryDetailCoverSize: CGSize {
        let baseWidth: CGFloat = 120
        let baseHeight: CGFloat = 168
        let aspectRatio = baseHeight / baseWidth

        let scaledWidth: CGFloat
        if isExtraLargeScreen {
            scaledWidth = baseWidth * 1.5  // macOS/iPad Pro: 180
        } else if isLargeScreen {
            scaledWidth = baseWidth * 1.25 // iPad: 150
        } else {
            scaledWidth = baseWidth        // iPhone: 120
        }

        return CGSize(width: scaledWidth, height: scaledWidth * aspectRatio)
    }

    // MARK: - 画廊详情预览图尺寸

    var galleryPreviewSize: CGSize {
        let baseWidth: CGFloat = 100
        let baseHeight: CGFloat = 142
        let aspectRatio = baseHeight / baseWidth

        let scaledWidth: CGFloat
        if isExtraLargeScreen {
            scaledWidth = baseWidth * 1.4  // macOS/iPad Pro: 140
        } else if isLargeScreen {
            scaledWidth = baseWidth * 1.2  // iPad: 120
        } else {
            scaledWidth = baseWidth        // iPhone: 100
        }

        return CGSize(width: scaledWidth, height: scaledWidth * aspectRatio)
    }

    var galleryPreviewGridColumns: Int {
        if isExtraLargeScreen {
            return Int(width / 160) // macOS: ~6-12列
        } else if isLargeScreen {
            return Int(width / 140) // iPad: ~5-7列
        } else {
            return Int(width / 110) // iPhone: ~3-4列
        }
    }

    // MARK: - 图片阅读器缩略图尺寸

    var readerThumbnailSize: CGSize {
        let baseWidth: CGFloat = 60
        let baseHeight: CGFloat = 84
        let aspectRatio = baseHeight / baseWidth

        let scaledWidth: CGFloat
        if isExtraLargeScreen {
            scaledWidth = baseWidth * 1.3  // macOS/iPad Pro: 78
        } else if isLargeScreen {
            scaledWidth = baseWidth * 1.15 // iPad: 69
        } else {
            scaledWidth = baseWidth        // iPhone: 60
        }

        return CGSize(width: scaledWidth, height: scaledWidth * aspectRatio)
    }

    var readerThumbnailBarHeight: CGFloat {
        if isExtraLargeScreen {
            return 120  // macOS/iPad Pro
        } else if isLargeScreen {
            return 110  // iPad
        } else {
            return 100  // iPhone
        }
    }

    // MARK: - NavigationSplitView 侧边栏宽度

    var splitViewSidebarWidth: (min: CGFloat, ideal: CGFloat, max: CGFloat) {
        if isExtraLargeScreen {
            return (min: 400, ideal: 480, max: 600)  // macOS/iPad Pro
        } else if isLargeScreen {
            return (min: 350, ideal: 400, max: 500)  // iPad
        } else {
            return (min: 280, ideal: 320, max: 400)  // iPhone (不太可能用到)
        }
    }

    // MARK: - 右侧抽屉宽度 (画廊列表筛选)

    var drawerWidth: CGFloat {
        if isExtraLargeScreen {
            return min(320, width * 0.25)  // macOS: 最多占 25%
        } else if isLargeScreen {
            return 300                      // iPad
        } else {
            return 280                      // iPhone
        }
    }

    // MARK: - 动态 Padding

    var horizontalPadding: CGFloat {
        if isExtraLargeScreen {
            return 24
        } else if isLargeScreen {
            return 20
        } else {
            return 16
        }
    }

    var verticalPadding: CGFloat {
        if isExtraLargeScreen {
            return 20
        } else if isLargeScreen {
            return 16
        } else {
            return 12
        }
    }

    var sectionSpacing: CGFloat {
        if isExtraLargeScreen {
            return 32
        } else if isLargeScreen {
            return 24
        } else {
            return 16
        }
    }

    // MARK: - 搜索建议浮层偏移

    var searchSuggestionsTopOffset: CGFloat {
        #if os(iOS)
        return 44  // iOS 搜索栏高度相对固定
        #else
        return 52  // macOS 搜索栏可能更高
        #endif
    }
}

nonisolated struct GalleryGridMetrics: Equatable, Sendable {
    let columns: Int
    let inset: CGFloat
    let spacing: CGFloat
    let verticalPadding: CGFloat

    static let legacy = Self(columns: 2, inset: EhSpacing.page, spacing: 10, verticalPadding: 6)

    static func android(paneWidth: CGFloat, viewport: CGSize, displayScale: CGFloat, thumbnailSize: Int) -> Self {
        let shortSide = min(viewport.width, viewport.height)
        let landscape = viewport.width > viewport.height
        let inset: CGFloat = shortSide >= 720 && landscape ? 76 : shortSide >= 600 ? 20 : 4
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

/// Gallery lists use Android’s detail-card minimum width, not thumbnail rounding.
nonisolated struct GalleryDetailGridMetrics: Equatable, Sendable {
    let columns: Int
    let inset: CGFloat
    let spacing: CGFloat

    init(paneWidth: CGFloat, viewport: CGSize, scale: CGFloat, detailSize: Int) {
        let shortSide = min(viewport.width, viewport.height)
        inset = shortSide >= 720 && viewport.width > viewport.height ? 76 : shortSide >= 600 ? 20 : 4
        spacing = shortSide >= 600 ? 4 : 0
        let target: CGFloat = detailSize == 1 ? 320 : 480
        columns = max(1, (Int(max(0, paneWidth) * scale) - 2 * Int(inset * scale)) / max(1, Int(target * scale)))
    }
}

/// Android uses two distinct measurements for its two preview grids.
nonisolated enum GalleryPreviewGridSurface {
    case detail, full

    static let artworkAspect: CGFloat = 0.667

    func inset(shortSide: CGFloat) -> CGFloat {
        switch self {
        case .detail: shortSide >= 600 ? 24 : 16
        case .full: 4
        }
    }

    var spacing: CGFloat { self == .detail ? 8 : 4 }

    func columns(paneWidth: CGFloat, shortSide: CGFloat, scale: CGFloat, thumbnailSize: Int) -> Int {
        let insetPixels = Int(inset(shortSide: shortSide) * scale)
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
    @Environment(\.galleryViewportSize) private var viewport
    @State private var measuredWidth: CGFloat = 0

    init(surface: GalleryPreviewGridSurface, @ViewBuilder content: () -> Content) {
        self.surface = surface
        self.content = content()
    }

    var body: some View {
        let width = measuredWidth > 0 ? measuredWidth : viewport?.width ?? 375
        let shortSide = viewport.map { min($0.width, $0.height) } ?? width
        let count = surface.columns(paneWidth: width, shortSide: shortSide, scale: scale,
                                    thumbnailSize: AppSettings.shared.thumbSize)
        let items = Array(repeating: GridItem(.flexible(minimum: 1), spacing: surface.spacing), count: count)
        LazyVGrid(columns: items, spacing: surface.spacing) { content }
            .scrollTargetLayout(isEnabled: surface == .full)
            .padding(.horizontal, surface.inset(shortSide: shortSide))
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
                measuredWidth = width
            }
    }
}

private struct GalleryViewportSizeKey: EnvironmentKey {
    static let defaultValue: CGSize? = nil
}

extension EnvironmentValues {
    var galleryViewportSize: CGSize? {
        get { self[GalleryViewportSizeKey.self] }
        set { self[GalleryViewportSizeKey.self] = newValue }
    }
}

// MARK: - SwiftUI Environment Key

struct ResponsiveLayoutKey: EnvironmentKey {
    static var defaultValue: ResponsiveLayout {
        ResponsiveLayout(size: CGSize(width: 375, height: 667))
    }
}

extension EnvironmentValues {
    var responsiveLayout: ResponsiveLayout {
        get { self[ResponsiveLayoutKey.self] }
        set { self[ResponsiveLayoutKey.self] = newValue }
    }
}

// MARK: - View Extension

extension View {
    /// 注入响应式布局环境
    func withResponsiveLayout(size: CGSize, horizontalSizeClass: UserInterfaceSizeClass? = nil) -> some View {
        let layout = ResponsiveLayout(size: size, horizontalSizeClass: horizontalSizeClass)
        return self.environment(\.responsiveLayout, layout)
    }
}

// MARK: - GeometryReader Wrapper

struct ResponsiveContainer<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let content: (ResponsiveLayout) -> Content

    var body: some View {
        GeometryReader { geometry in
            let layout = ResponsiveLayout(
                size: geometry.size,
                horizontalSizeClass: horizontalSizeClass
            )
            content(layout)
                .environment(\.responsiveLayout, layout)
        }
    }
}
