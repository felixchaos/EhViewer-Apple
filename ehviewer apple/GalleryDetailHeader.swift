//
//  GalleryDetailHeader.swift
//  ehviewer apple
//
//  gallery_detail_header.xml: the coloured band with the cover, title, uploader,
//  category and the three-dot button, the "new version" label and the action card
//  with 下载 / 阅读 (docs/android-spec/detail.md A.4, theme.md §8).
//

import SwiftUI
import EhModels
import EhSettings

/// Sizes from gallery_detail_header.xml and dimens.xml.
enum GalleryDetailHeaderMetrics {
    /// `gallery_detail_thumb_width` x `gallery_detail_thumb_height`.
    static let cover = CGSize(width: 128, height: 192)
    /// The `Space` under the colour block: the action card sits half on the band.
    static let bandInset: CGFloat = 24
    static let titleSize: CGFloat = 20
    static let uploaderSize: CGFloat = 16
    /// `other_actions`: 48 x 56 with 12 / 16 padding around a 24dp icon.
    static let menuButton = CGSize(width: 48, height: 56)
}

struct GalleryDetailHeader: View {
    struct Content {
        var title: String
        /// The raw `title` copied by a tap on the title; nil until the detail has it.
        var copyableTitle: String?
        var uploader: String?
        var category: EhCategory?
        var coverURL: URL?
        var downloadText: String
        var downloadAccessibility: String
        var downloadEnabled: Bool
        var hasNewVersions: Bool
    }

    struct Actions {
        var cover: () -> Void
        var coverAccepted: (URL, ThumbnailReceipt) -> Void
        var title: () -> Void
        var uploader: () -> Void
        var blockUploader: () -> Void
        var category: () -> Void
        var menu: () -> Void
        var newVersions: () -> Void
        var download: () -> Void
        var read: () -> Void
    }

    let content: Content
    let actions: Actions
    @Environment(\.galleryViewportSize) private var viewport

    private var keyline: CGFloat { GalleryKeyline.margin(viewport: viewport) }

    var body: some View {
        VStack(spacing: 0) {
            viewHead
            if content.hasNewVersions { newVersion }
            actionCard
        }
        .background(alignment: .top) {
            // `color_bg`: elevation 4dp, ending 24dp above the header's bottom.
            EhColor.contentThemePrimary
                .shadow(color: .black.opacity(0.24), radius: 3, y: 2)
                .padding(.bottom, GalleryDetailHeaderMetrics.bandInset)
                .accessibilityHidden(true)
        }
    }

    // MARK: view_head

    private var viewHead: some View {
        HStack(alignment: .top, spacing: 0) {
            cover
                .padding(keyline)
            VStack(alignment: .leading, spacing: 0) {
                title
                uploader
                category
            }
            .padding(.top, keyline)
            .padding(.trailing, keyline)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // `other_actions` is aligned to the parent's top and end and drawn over the title.
        .overlay(alignment: .topTrailing) { menuButton }
    }

    @ViewBuilder
    private var cover: some View {
        let size = GalleryDetailHeaderMetrics.cover
        if let url = content.coverURL {
            Button(action: actions.cover) {
                // LoadImageView, fitCenter, nothing drawn until it loads.
                CachedAsyncImage(url: url, showProgress: false, fixCoverLink: AppSettings.shared.fixThumbUrl,
                                 onAccepted: { actions.coverAccepted(url, $0) }) { image in
                    image.resizable().aspectRatio(contentMode: .fit)
                } placeholder: {
                    Color.clear
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看封面")
            .accessibilityIdentifier("gallery-detail-open-cover")
        } else {
            Color.clear.frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private var title: some View {
        let text = Text(verbatim: content.title)
            .font(.system(size: GalleryDetailHeaderMetrics.titleSize))
            .foregroundStyle(EhColor.onPrimary)
            .lineLimit(5)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        if content.copyableTitle != nil {
            Button(action: actions.title) {
                text.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("复制原始标题")
            .accessibilityIdentifier("gallery-detail-copy-title")
        } else {
            text
        }
    }

    @ViewBuilder
    private var uploader: some View {
        if let uploader = content.uploader {
            Text(verbatim: uploader)
                .font(.system(size: GalleryDetailHeaderMetrics.uploaderSize))
                .foregroundStyle(EhColor.onPrimary)
                .lineLimit(1)
                .padding(.top, 8)
                .contentShape(Rectangle())
                .onTapGesture(perform: actions.uploader)
                .onLongPressGesture(perform: actions.blockUploader)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(uploader)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { actions.uploader() }
                .accessibilityAction(named: Text("屏蔽上传者")) { actions.blockUploader() }
                .accessibilityIdentifier("gallery-detail-uploader")
        }
    }

    @ViewBuilder
    private var category: some View {
        if let category = content.category {
            Button(action: actions.category) {
                // No background: the category colour is the text colour on the band.
                Text(verbatim: category.displayName.uppercased())
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(category.color)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            .accessibilityIdentifier("gallery-detail-category")
        }
    }

    private var menuButton: some View {
        Button(action: actions.menu) {
            // `v_dots_vertical_secondary_dark_x24`: #4DFFFFFF.
            Image("v_dots_vertical_secondary_dark_x24")
                .renderingMode(.template)
                .foregroundStyle(EhColor.onPrimary)
                .frame(width: GalleryDetailHeaderMetrics.menuButton.width,
                       height: GalleryDetailHeaderMetrics.menuButton.height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多")
        .accessibilityIdentifier("gallery-detail-menu-compact")
        .anchorPreference(key: GalleryDetailMenuAnchor.self, value: .bounds) { $0 }
    }

    // MARK: new_version, action_card

    private var newVersion: some View {
        Button(action: actions.newVersions) {
            // ButtonNewVersion on `new_version_style` (#E6FFEB3B, 9dp corners).
            Text("点击查看新的画廊版本")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(EhColor.info)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .frame(minWidth: 88)
                .background(Color(red: 1, green: 0.922, blue: 0.231).opacity(0.9),
                            in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .accessibilityIdentifier("gallery-detail-new-versions")
    }

    private var actionCard: some View {
        HStack(spacing: 0) {
            cardButton(content.downloadText, color: EhColor.textThemePrimary, action: actions.download)
                .disabled(!content.downloadEnabled)
                .accessibilityLabel(content.downloadAccessibility)
                .accessibilityIdentifier("gallery-detail-download")
            EhColor.divider
                .frame(width: 1)
                .padding(.vertical, 8)
                .accessibilityHidden(true)
            cardButton("阅读", color: EhColor.textThemeAccent, action: actions.read)
                .accessibilityIdentifier("gallery-detail-read")
        }
        .fixedSize(horizontal: false, vertical: true)
        .ehCard(cornerRadius: 2)
        // `cardUseCompatPadding`: the shadow's room around a 2dp elevation.
        .padding(.horizontal, keyline + 2)
        .padding(.vertical, 3)
    }

    private func cardButton(_ title: String, color: EhRole, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // ButtonInCard: Button text appearance (14sp medium), bold, min 48dp high.
            Text(verbatim: title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(color)
                .padding(8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Where the three-dot button is, for the popup menu that opens over it.
struct GalleryDetailMenuAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// `dialog_gallery_cover.xml`: the cover on black, fitCenter; a tap anywhere closes it.
struct DetailCoverPreview: View {
    let url: URL
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Button(action: onClose) {
                    Color.black.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭封面预览")
                .accessibilityIdentifier("gallery-cover-preview-close")

                CachedAsyncImage(url: url, fixCoverLink: AppSettings.shared.fixThumbUrl,
                                 animatedContentMode: .fit,
                                 failureMessage: "封面加载失败") { image in
                    image.resizable()
                        .scaledToFit()
                        .accessibilityLabel("封面")
                        .accessibilityIdentifier("gallery-cover-preview-image")
                } placeholder: {
                    Color.clear
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .allowsHitTesting(false)
            }
        }
        .background(.black)
        .ignoresSafeArea()
        .accessibilityAction(.escape, onClose)
        #if os(macOS)
        .onExitCommand(perform: onClose)
        #endif
    }
}
