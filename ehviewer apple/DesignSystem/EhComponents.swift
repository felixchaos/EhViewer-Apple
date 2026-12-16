//
//  EhComponents.swift
//  ehviewer apple
//
//  设计系统 — 复用组件
//
//  这一层只做呈现，不持有业务状态：所有数据经参数传入，所有交互经闭包回调。
//  这样同一个组件能同时服务列表、收藏、下载、历史几处，改样式只改一个地方。
//

import SwiftUI
import EhModels
import EhSettings

// MARK: - 封面

/// 带分类角标的封面缩略图。
///
/// 分类色块贴在封面**右上角**，与 Android 端 `item_gallery_grid_new.xml` 一致：
/// 那里是一块 32×24dp 的分类色 TextView（`layout_gravity="top|right"`），
/// 上面再叠白色粗体的语言代码。
///
/// 此前我做成了封面左侧的 3px 色条——那是我自己的发挥，两端对不上，
/// 而且色条太细，在小尺寸缩略图上几乎看不出是什么颜色。角标既能看清，
/// 又顺带给语言代码找到了位置，不必再占元信息行的一格。
struct EhCoverThumbnail: View {
    let url: String?
    let size: CGSize
    /// 传 nil 则不显示角标（历史、下载等不需要分类的场合）
    var category: EhCategory? = nil
    /// 叠在角标上的语言代码（CN / JP / EN…），与 Android 的 simple_language 对应
    var language: String? = nil
    var cornerRadius: CGFloat = EhRadius.thumbnail
    /// 0...1，显示在底部的阅读进度；nil 表示不显示
    var readProgress: Double? = nil
    var contentMode: ContentMode = .fill
    var onAccepted: ((ThumbnailReceipt) -> Void)? = nil

    var body: some View {
        let cover = CachedAsyncImage(url: url.flatMap { $0.isEmpty ? nil : URL(string: $0) }, showProgress: false,
                                     fixCoverLink: AppSettings.shared.fixThumbUrl, onAccepted: onAccepted) { image in
            image.resizable().aspectRatio(contentMode: contentMode)
        } placeholder: {
            EhColor.controlHighlight
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        // A bare cover (the list card's) takes no badge, progress or corner layers: each is a
        // modifier more for every card built while a list scrolls.
        if category == nil && readProgress == nil && cornerRadius == 0 {
            cover
        } else {
            decorated(cover)
        }
    }

    private func decorated(_ cover: some View) -> some View {
        cover
        .overlay(alignment: .topTrailing) {
            if let category {
                // 角标带上分类名本身。此前只有一块纯色 + 语言代码，
                // 而多数画廊没有语言字段，角标就成了一块无字的色块；
                // 分类名反而挤在卡片内部，占掉本该留给标签的位置。
                HStack(spacing: 3) {
                    Text(category.name)
                    if let language, !language.isEmpty {
                        Text("·").opacity(0.7)
                        Text(language)
                    }
                }
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(category.color)
            }
        }
        .overlay(alignment: .bottom) {
            if let readProgress {
                GeometryReader { geo in
                    Rectangle()
                        .fill(EhColor.accent)
                        .frame(
                            width: geo.size.width * max(0, min(1, readProgress)),
                            height: EhSize.progressBarHeight
                        )
                }
                .frame(height: EhSize.progressBarHeight)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - 评分

/// 数值 + 细色条的评分呈现，取代五颗星。
///
/// 五颗星在 15px 的行高里只能画得很小，且半星难以辨认；数值加一条 2px 的条
/// 既精确又省空间。是否显示由 `AppSettings.showGalleryRating` 控制。
/// 五颗星 + 数值。对齐 Android SimpleRatingView：半星粒度，空星是描边。
///
/// 原来画的是一条进度条。条形在「4.5 和 4.0 差多少」这个问题上完全没有刻度，
/// 用户得去读旁边那个数字；星星本身就是刻度，扫一眼就知道。
struct EhStarRating: View {
    let rating: Double
    var starSize: CGFloat = 12
    var spacing: CGFloat = 1.5

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<5, id: \.self) { i in
                // 每颗星取这一格里剩下的评分：>=1 满星，>=0.5 半星，否则空星
                let remain = rating - Double(i)
                Image(systemName: remain >= 0.75 ? "star.fill"
                                : remain >= 0.25 ? "star.leadinghalf.filled"
                                : "star")
                    .font(.system(size: starSize))
                    .foregroundStyle(EhColor.ratingStar)
            }
        }
    }
}

struct EhRatingRow: View {
    /// GalleryInfo.rating 是 Float，这里统一收成 Double 由构造器转换
    let rating: Double
    /// 右侧附加文字（发布时间等）
    var trailingText: String? = nil
    var starSize: CGFloat = 12

    init(rating: Double, trailingText: String? = nil, starSize: CGFloat = 12) {
        self.rating = rating
        self.trailingText = trailingText
        self.starSize = starSize
    }

    init(rating: Float, trailingText: String? = nil, starSize: CGFloat = 12) {
        self.init(rating: Double(rating), trailingText: trailingText, starSize: starSize)
    }

    var body: some View {
        HStack(spacing: EhSpacing.meta) {
            EhStarRating(rating: rating, starSize: starSize)

            Text(String(format: "%.2f", rating))
                .font(EhFont.mono(11, weight: .semibold))
                .foregroundStyle(EhColor.textSecondary)

            if let trailingText {
                Spacer(minLength: 4)
                Text(trailingText)
                    .font(EhFont.mono(11))
                    .foregroundStyle(EhColor.textTertiary)
            }
        }
    }
}

// MARK: - 顶部横向切页

/// 首页/订阅/热门/排行 的横向切页。The selected tab carries a 2pt `colorAccent` indicator, like TabLayout.
///
/// 取代原先「更多」标签页里的二级跳转：这四者是同一类内容的不同数据源，
/// 放在同一层级横向切换比藏进二级菜单更符合它们的关系。
struct EhTopTabs<T: Hashable>: View {
    let items: [(value: T, title: String)]
    @Binding var selection: T

    @Namespace private var underline

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                ForEach(items, id: \.value) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) { selection = item.value }
                    } label: {
                        VStack(spacing: 6) {
                            Text(item.title)
                                .font(.system(size: 15, weight: selection == item.value ? .semibold : .regular))
                                .foregroundStyle(selection == item.value ? EhColor.textPrimary : EhColor.textSecondary)

                            Group {
                                if selection == item.value {
                                    Capsule()
                                        .fill(EhColor.accent)
                                        .matchedGeometryEffect(id: "underline", in: underline)
                                } else {
                                    Color.clear
                                }
                            }
                            .frame(height: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, EhSpacing.page)
        }
        .frame(height: 36)
    }
}

// MARK: - 胶囊过滤器

/// 横向滚动的胶囊过滤条（下载状态、收藏夹、排行榜周期等）
struct EhFilterPills<T: Hashable>: View {
    let items: [(value: T, title: String)]
    @Binding var selection: T

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.value) { item in
                    let isSelected = selection == item.value
                    Button {
                        selection = item.value
                    } label: {
                        Text(item.title)
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? EhColor.onPrimary : EhColor.textSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background {
                                Capsule().fill(isSelected ? EhColor.accent : EhColor.controlHighlight)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, EhSpacing.page)
        }
        .frame(height: 46)
    }
}

// MARK: - 分段控件

/// Segmented control filled with `colorAccent` (the checked-control colour), 用于阅读方向、主题、排行周期等互斥选项
struct EhSegmented<T: Hashable>: View {
    let items: [(value: T, title: String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.value) { item in
                let isSelected = selection == item.value
                Button {
                    selection = item.value
                } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isSelected ? EhColor.onPrimary : EhColor.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            RoundedRectangle(cornerRadius: EhRadius.smallControl, style: .continuous)
                                .fill(isSelected ? EhColor.accent : EhColor.controlHighlight)
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 空态与错误态

/// 统一的空态 / 错误态。
///
/// 错误态优先于空态：加载失败时列表也是空的，但此时该显示的是「重试」而不是
/// 「去搜点什么」——把用户往错误的方向引导比不引导更糟。
struct EhStateView: View {
    enum Kind {
        case empty(symbol: String, title: String, message: String)
        case error(title: String, message: String)
    }

    let kind: Kind
    var primaryAction: (title: String, action: () -> Void)? = nil
    var secondaryAction: (title: String, action: () -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbolName)
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(isError ? EhColor.danger : EhColor.textTertiary)

            VStack(spacing: 6) {
                Text(title)
                    .font(EhFont.title)
                    .foregroundStyle(EhColor.textPrimary)
                Text(message)
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.textSecondary)
                    .multilineTextAlignment(.center)
            }

            if primaryAction != nil || secondaryAction != nil {
                HStack(spacing: 10) {
                    if let primaryAction {
                        Button(primaryAction.title, action: primaryAction.action)
                            .buttonStyle(EhFilledButtonStyle())
                    }
                    if let secondaryAction {
                        Button(secondaryAction.title, action: secondaryAction.action)
                            .buttonStyle(EhTintedButtonStyle())
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isError: Bool { if case .error = kind { return true }; return false }

    private var symbolName: String {
        switch kind {
        case .empty(let symbol, _, _): return symbol
        case .error: return "exclamationmark.triangle"
        }
    }

    private var title: String {
        switch kind {
        case .empty(_, let t, _), .error(let t, _): return t
        }
    }

    private var message: String {
        switch kind {
        case .empty(_, _, let m), .error(_, let m): return m
        }
    }
}

// MARK: - 按钮样式

/// Filled button: Material Button on `colorPrimary` with white text.
struct EhFilledButtonStyle: ButtonStyle {
    var height: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(EhFont.button)
            .foregroundStyle(EhColor.onPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: EhRadius.control, style: .continuous)
                    .fill(EhColor.primary)
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// 弱填充的次按钮
struct EhTintedButtonStyle: ButtonStyle {
    var height: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(EhFont.button)
            .foregroundStyle(EhColor.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: EhRadius.control, style: .continuous)
                    .fill(EhColor.controlHighlight)
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// 详情页操作区的方形图标按钮
struct EhSquareIconButton: View {
    let symbol: String
    var tint: EhRole = EhColor.textPrimary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: EhSize.actionSquareButton, height: EhSize.actionSquareButton)
                .background {
                    RoundedRectangle(cornerRadius: EhRadius.control, style: .continuous)
                        .fill(EhColor.controlHighlight)
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 行分隔

/// 列表行之间的 hairline。用它而不是系统 List 分隔线，
/// 因为系统分隔线的缩进与颜色都无法对齐设计稿。
struct EhHairline: View {
    var inset: CGFloat = 0
    var body: some View {
        Rectangle()
            .fill(EhColor.divider)
            .frame(height: 0.5)
            .padding(.leading, inset)
    }
}
