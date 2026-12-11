//
//  GalleryDetailBlocks.swift
//  ehviewer apple
//
//  The blocks under the detail header, in gallery_detail_content.xml's order:
//  info, actions, tags, comments preview and previews (docs/android-spec/detail.md A.5-A.9).
//

import SwiftUI
import EhModels
import EhSettings

/// `galleryDetailDivider` between the blocks (`showDividers=middle`, inset by the keyline).
struct GalleryDetailDivider: View {
    let keyline: CGFloat

    var body: some View {
        EhColor.divider
            .frame(height: 1)
            .padding(.horizontal, keyline)
            .accessibilityHidden(true)
    }
}

/// An unstyled TextView: TextAppearance.Material.Small (14sp).
private let detailTextSize: CGFloat = 14

// MARK: - Info (gallery_detail_info.xml)

struct GalleryDetailInfoBlock: View {
    let language: String
    /// `<start>/<pages>P`.
    let pages: String
    let size: String
    let favoriteCount: Int
    let posted: String
    let keyline: CGFloat
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack(spacing: 0) {
                        Text(verbatim: language).frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: pages)
                        Text(verbatim: size).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    HStack(spacing: 0) {
                        Text(verbatim: "♥ \(favoriteCount)").frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: posted).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .lineLimit(1)
                .foregroundStyle(EhColor.textPrimary)
                .padding(.horizontal, 16)
                Text("查看更多信息")
                    .foregroundStyle(EhColor.textThemeAccent)
                    .padding(.top, 16)
            }
            .font(.system(size: detailTextSize))
            .padding(keyline)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看更多信息")
        .accessibilityIdentifier("gallery-detail-more-information")
    }
}

// MARK: - Actions (gallery_detail_actions.xml)

struct GalleryDetailActionsBlock: View {
    struct Favorite {
        let isFavorited: Bool
        let label: String
        let enabled: Bool
        let toggle: () -> Void
        let pickFolder: () -> Void
    }

    let favorite: Favorite
    let rate: () -> Void
    let rateEnabled: Bool
    let shareURL: URL?
    let torrentCount: Int
    let torrent: () -> Void
    let archive: () -> Void
    let hath: () -> Void
    let similar: (() -> Void)?
    let coverSearch: (() -> Void)?
    let coverSearchEnabled: Bool
    let rating: Float
    let ratingCount: Int
    let showsRating: Bool
    let keyline: CGFloat
    @State private var scrollWidth: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            // HorizontalScrollView, centred while the row fits (layout_gravity=center_horizontal).
            ScrollView(.horizontal, showsIndicators: false) {
                row.frame(minWidth: scrollWidth)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { scrollWidth = $0 }
            .accessibilityIdentifier("gallery-detail-actions")
            ratingBar
        }
        .padding(.vertical, keyline)
        .frame(maxWidth: .infinity)
    }

    private var row: some View {
        HStack(alignment: .top, spacing: keyline) {
            heart
            item("v_thumb_up_primary_x48", "评分", id: "gallery-detail-rate", action: rate)
                .disabled(!rateEnabled)
            if let shareURL {
                ShareLink(item: shareURL, preview: SharePreview("画廊链接")) {
                    label("v_share_primary_x48", "分享")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gallery-detail-share")
            }
            item("v_utorrent_primary_x48", "种子 (\(torrentCount))", id: "gallery-detail-torrents", action: torrent)
            item("v_archiver_primary_x48", "档案", id: "gallery-detail-archive", action: archive)
            item("v_archive_hh_primary_x48", "H@H", id: "gallery-detail-hath", action: hath)
            item("v_similar_primary_x48", "相似画廊", id: "gallery-detail-similar", action: similar ?? {})
                .disabled(similar == nil)
            if let coverSearch {
                item("v_file_find_primary_x48", "搜索封面", id: "gallery-detail-cover-search", action: coverSearch)
                    .disabled(!coverSearchEnabled)
            }
        }
        .padding(.horizontal, keyline)
        .fixedSize()
    }

    /// `heart_group`: tap toggles; long-press picks a folder while not yet favourited.
    private var heart: some View {
        label(favorite.isFavorited ? "v_heart_primary_x48" : "v_heart_outline_primary_x48", favorite.label)
            .contentShape(Rectangle())
            .onTapGesture { if favorite.enabled { favorite.toggle() } }
            .onLongPressGesture { if favorite.enabled && !favorite.isFavorited { favorite.pickFolder() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(favorite.label)
            .accessibilityAddTraits(favorite.isFavorited ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { if favorite.enabled { favorite.toggle() } }
            .accessibilityAction(named: Text("选择收藏夹")) {
                if favorite.enabled && !favorite.isFavorited { favorite.pickFolder() }
            }
            .accessibilityIdentifier("gallery-detail-favorite")
    }

    private func item(_ icon: String, _ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(icon, title) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
    }

    /// A TextView with its 48dp icon above (drawablePadding 8dp), `textColorPrimary`.
    private func label(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 8) {
            Image(icon)
                .renderingMode(.template)
                .resizable()
                .frame(width: 48, height: 48)
                .foregroundStyle(EhColor.drawableThemePrimary)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(.system(size: detailTextSize))
                .foregroundStyle(EhColor.textPrimary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    /// AppCompatRatingBar (indicator, RatingBarTheme yellow) and `rating_text`; INVISIBLE,
    /// keeping their room, when the rating setting is off.
    private var ratingBar: some View {
        VStack(spacing: 0) {
            GalleryRatingStars(rating: rating)
                .padding(.top, 8)
                .accessibilityHidden(true)
            Text(verbatim: GalleryRatingText.summary(rating, count: ratingCount))
                .font(.system(size: detailTextSize))
                .foregroundStyle(EhColor.textPrimary)
                .accessibilityIdentifier("gallery-detail-rating-text")
        }
        .opacity(showsRating ? 1 : 0)
        .accessibilityHidden(!showsRating)
    }
}

/// Five 48dp AppCompat rating stars in half steps, both states in `yellow_800`.
struct GalleryRatingStars: View {
    let rating: Float
    var starSize: CGFloat = 48

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<5) { index in
                Image(systemName: symbol(index))
                    .font(.system(size: starSize * 0.7))
                    .foregroundStyle(EhColor.ratingStar)
                    .frame(width: starSize, height: starSize)
            }
        }
    }

    private func symbol(_ index: Int) -> String {
        let steps = Int((rating * 2).rounded()) - index * 2
        return steps >= 2 ? "star.fill" : steps == 1 ? "star.leadinghalf.filled" : "star"
    }
}

// MARK: - Tags (gallery_detail_tags.xml, gallery_tag_group.xml, item_gallery_tag.xml)

struct GalleryDetailTagsBlock: View {
    struct Chip: Identifiable {
        /// `<group>:<tag>` in English: what a tap searches.
        let id: String
        let label: String
    }

    struct Group: Identifiable {
        let id: String
        let namespace: String
        let tags: [Chip]
    }

    let groups: [Group]
    let keyline: CGFloat
    let tap: (String) -> Void
    let longPress: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if groups.isEmpty {
                Text("暂无标签")
                    .font(.system(size: detailTextSize))
                    .foregroundStyle(EhColor.textThemeAccent)
                    .frame(maxWidth: .infinity)
            }
            ForEach(groups) { group in
                HStack(alignment: .top, spacing: 0) {
                    GalleryTagChip(text: group.namespace, fill: EhColor.tagGroupBackground)
                        .fixedSize()
                    GalleryTagFlowLayout {
                        ForEach(group.tags) { chip in
                            GalleryTagChip(text: chip.label, fill: EhColor.tagBackground)
                                .contentShape(Rectangle())
                                .onTapGesture { tap(chip.id) }
                                .onLongPressGesture { longPress(chip.id) }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(chip.label)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { tap(chip.id) }
                                .accessibilityAction(named: Text("更多操作")) { longPress(chip.id) }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(keyline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// `item_gallery_tag`: CardMessage (14sp, one line, ellipsized), white on a pill
/// (RoundSideRectDrawable), padding 12 / 4dp, margin 4dp.
struct GalleryTagChip: View {
    let text: String
    let fill: EhRole

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 14))
            .foregroundStyle(EhColor.onPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Capsule().fill(fill))
            .padding(4)
    }
}

/// AutoWrapLayout: left to right, a new line when the next chip does not fit; the first
/// chip of a line is measured at most the line's width (and then ellipsizes).
struct GalleryTagFlowLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(in: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(in: bounds.width, subviews: subviews)
        for (index, placement) in result.placements.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + placement.origin.x, y: bounds.minY + placement.origin.y),
                                  proposal: placement.proposal)
        }
    }

    private struct Placement {
        let origin: CGPoint
        let proposal: ProposedViewSize
    }

    private func layout(in width: CGFloat, subviews: Subviews) -> (placements: [Placement], size: CGSize) {
        let limit = max(0, width)
        var placements: [Placement] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            var proposal = ProposedViewSize.unspecified
            var size = subview.sizeThatFits(proposal)
            if x > 0, x + size.width > limit {
                x = 0
                y += lineHeight
                lineHeight = 0
            }
            if size.width > limit {
                proposal = ProposedViewSize(width: limit, height: nil)
                size = subview.sizeThatFits(proposal)
                size.width = min(size.width, limit)
            }
            placements.append(Placement(origin: CGPoint(x: x, y: y), proposal: proposal))
            x += size.width
            lineHeight = max(lineHeight, size.height)
            maxX = max(maxX, x)
        }
        return (placements, CGSize(width: maxX, height: y + lineHeight))
    }
}

// MARK: - Comments (gallery_detail_comments.xml, item_gallery_comment.xml)

struct GalleryDetailCommentsBlock: View {
    let comments: [GalleryDetailViewModel.ProcessedComment]
    let keyline: CGFloat
    let open: () -> Void

    /// GalleryDetailScene.bindComments: `maxShowCount = 2`.
    private static let maxShowCount = 2

    private var footer: String {
        if comments.isEmpty { return "暂无评论" }
        return comments.count > Self.maxShowCount ? "查看更多评论" : "已显示所有评论"
    }

    var body: some View {
        Button(action: open) {
            VStack(spacing: keyline) {
                ForEach(comments.prefix(Self.maxShowCount)) { comment in
                    GalleryCommentRow(user: comment.user, time: comment.time) {
                        Text(verbatim: comment.body)
                            .lineLimit(5)
                    }
                }
                Text(footer)
                    .font(.system(size: detailTextSize))
                    .foregroundStyle(EhColor.textThemeAccent)
            }
            .padding(keyline)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("gallery-detail-comments")
    }
}

/// `item_gallery_comment`: user at the start, time at the end, the body under them.
struct GalleryCommentRow<CommentBody: View>: View {
    let user: String
    let time: Date
    @ViewBuilder let commentBody: () -> CommentBody
    @Environment(\.galleryViewportSize) private var viewport

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: user)
                Spacer(minLength: 8)
                Text(verbatim: GalleryCommentText.timeAgo(time))
            }
            .font(.system(size: detailTextSize))
            .foregroundStyle(EhColor.textSecondary)
            .lineLimit(1)
            commentBody()
                .font(.system(size: detailTextSize))
                .foregroundStyle(EhColor.textPrimary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, GalleryKeyline.margin(viewport: viewport))
        .padding(.vertical, 8)
    }
}

// MARK: - Previews (gallery_detail_previews.xml, item_gallery_preview.xml)

struct GalleryDetailPreviewsBlock: View {
    let previews: [PreviewItem]
    let previewPages: Int
    let keyline: CGFloat
    let open: () -> Void
    let read: (Int) -> Void

    private var footer: String {
        if previewPages <= 0 || previews.isEmpty { return "没有预览" }
        return previewPages == 1 ? "已显示所有预览" : "查看更多预览"
    }

    var body: some View {
        VStack(spacing: keyline) {
            if !previews.isEmpty {
                GalleryPreviewTileGrid(surface: .detail) {
                    ForEach(previews) { preview in
                        Button { read(preview.position) } label: {
                            GalleryPreviewCell(preview: preview)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(preview.position + 1) 页预览")
                        .accessibilityIdentifier("gallery-detail-preview-\(preview.position + 1)")
                    }
                }
            }
            // The whole block opens GalleryPreviewsScene; the footer is its visible entry.
            Button(action: open) {
                Text(footer)
                    .font(.system(size: detailTextSize))
                    .foregroundStyle(EhColor.textThemeAccent)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("gallery-detail-all-previews")
        }
        .padding(.vertical, keyline)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

/// `item_gallery_preview`: the thumb, then its page number centred under it.
struct GalleryPreviewCell: View {
    let preview: PreviewItem

    var body: some View {
        VStack(spacing: 0) {
            GalleryPreviewArtwork(type: preview.type)
            Text(verbatim: "\(preview.position + 1)")
                .font(.system(size: detailTextSize))
                .foregroundStyle(EhColor.textSecondary)
                .frame(maxWidth: .infinity)
        }
        .contentShape(Rectangle())
    }
}
