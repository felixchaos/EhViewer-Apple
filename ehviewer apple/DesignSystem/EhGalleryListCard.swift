//
//  EhGalleryListCard.swift
//  ehviewer apple
//
//  Android `item_gallery_list_new.xml` / `item_gallery_list.xml`: the CardView row
//  of the gallery list (GalleryAdapterNew), History, Favorites and Downloads.
//  Thumb at the left; title and uploader beside it from the top; rating above
//  the category chip, both on the thumb's bottom; marks, language and pages
//  above the posted time at the right edge.
//

import SwiftUI
import EhModels

#if canImport(UIKit)
import UIKit
private typealias PlatformFont = UIFont
#else
import AppKit
private typealias PlatformFont = NSFont
private extension NSFont {
    /// UIFont.lineHeight's metric, which AppKit does not name.
    var lineHeight: CGFloat { ascender - descender + leading }
}
#endif

struct EhGalleryListCard: View {
    let gallery: GalleryInfo
    var preferJpnTitle = false
    /// `pages` beside the language; History binds none (HistoryScene.onBindViewHolder).
    var pages: String? = nil
    var isDownloaded = false
    var isFavourited = false
    /// Checked in a selection: `contentColorReactive` activated.
    var isActivated = false
    /// `show_gallery_rating` off leaves the rating INVISIBLE (it keeps its space).
    var showsRating = true
    /// GalleryAdapterNew's thumb click (list type only): the thumbnail's and the card's frames
    /// in global coordinates, where the tag popup opens.
    var onThumbTap: ((_ thumb: CGRect, _ card: CGRect) -> Void)? = nil
    /// A thumbnail tap waiting for the card's window frame. The frame is measured once, when
    /// the tap asks for it: tracked all the time, it changed on every scrolled frame and on
    /// every frame of a scene slide, and its tracker ran for every visible card each time.
    @State private var measuresFrame = false

    /// The adapters measure `item_gallery_list_thumb_height.xml` (two title lines,
    /// one uploader line, the rating and the category chip with their margins) and
    /// use that height with a 2:3 width (GalleryAdapterNew.java:104-107).
    static let thumbSize: CGSize = {
        let title = PlatformFont.systemFont(ofSize: 16).lineHeight
        let message = PlatformFont.systemFont(ofSize: 14).lineHeight
        let height = (4 + 2 * title) + (2 + message) + (2 + EhSimpleRating.height)
            + (4 + 2 + message + 2 + 8)
        let rounded = height.rounded()
        return CGSize(width: (rounded * 2 / 3).rounded(), height: rounded)
    }()

    var body: some View {
        let _ = EhBodyCounter.count("EhGalleryListCard")
        // The card's size depends on nothing inside it: the thumbnail's height by the width the
        // list gives. The thumbnail and the text lie over that frame, so the lazy grid sizing a
        // card lays out none of its content; with the content itself side by side in a stack,
        // sizing each new row ran the stack's layout over the thumbnail and every text first.
        Color.clear
            .frame(maxWidth: .infinity, minHeight: Self.thumbSize.height, maxHeight: Self.thumbSize.height)
            // FixedThumb: centerCrop while the cover's aspect is within 0.333...1.333.
            .overlay(alignment: .topLeading) { thumb }
            .overlay { details.padding(.leading, Self.thumbSize.width) }
            .background { if measuresFrame { frameReader } }
            .ehReactiveCard(activated: isActivated)
            .contentShape(Rectangle())
    }

    /// Title and uploader from the top, rating over the category chip at the bottom; marks,
    /// language and pages over the posted time at the bottom right.
    private var details: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                // CardTitle: 16sp, two lines.
                Text(gallery.suitableTitle(preferJpn: preferJpnTitle))
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.textPrimary)
                    .lineLimit(2)
                    .padding(.top, 4)
                // CardMessage: 14sp, one line.
                Text(gallery.uploader ?? "")
                    .font(.system(size: 14))
                    .foregroundStyle(EhColor.textSecondary)
                    .lineLimit(1)
                    .padding(.top, 2)
                Spacer(minLength: 0)
                EhSimpleRating(rating: gallery.rating)
                    .opacity(showsRating ? 1 : 0)
                    .padding(.bottom, 4)
                    .accessibilityLabel("评分 \(String(format: "%.1f", gallery.rating))")
                    .accessibilityHidden(!showsRating)
                Text(Self.categoryText(gallery.category))
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(gallery.category.color)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 0) {
                // spacer_x6 between the marks, language and pages; centred vertically.
                HStack(spacing: 6) {
                    if isDownloaded {
                        EhDrawableIcon("v_download_x16", size: 16)
                            .accessibilityLabel("已下载")
                            .accessibilityIdentifier("gallery-row-download-registration")
                    }
                    if isFavourited {
                        EhDrawableIcon("v_heart_x16", size: 16)
                            .accessibilityLabel("已收藏")
                            .accessibilityIdentifier("gallery-row-favorite-membership")
                    }
                    if let language = gallery.simpleLanguage, !language.isEmpty {
                        Text(language)
                    }
                    if let pages {
                        Text(pages)
                    }
                }
                Text(gallery.posted ?? "")
                    .padding(.bottom, 4)
            }
            .font(.system(size: 14))
            .foregroundStyle(EhColor.textSecondary)
            .lineLimit(1)
            .padding(.trailing, 6)
        }
    }

    @ViewBuilder
    private var thumb: some View {
        let cover = EhCoverThumbnail(url: gallery.thumb, size: Self.thumbSize, cornerRadius: 0, contentMode: .fill)
        if onThumbTap != nil {
            cover
                .contentShape(Rectangle())
                .onTapGesture { measuresFrame = true }
                .accessibilityElement()
                .accessibilityLabel("标签")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { measuresFrame = true }
                .accessibilityIdentifier("gallery-list-thumb-\(gallery.gid)")
        } else {
            cover.accessibilityHidden(true)
        }
    }

    /// Reads the card's window frame once for a thumbnail tap. The thumbnail lies at the card's
    /// top leading corner at its fixed size, so its frame follows from the card's.
    private var frameReader: some View {
        Color.clear.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { card in
            measuresFrame = false
            onThumbTap?(CGRect(origin: card.origin, size: Self.thumbSize), card)
        }
    }

    /// EhUtils.getCategory: the lowercase site name, shown upper-cased (`textAllCaps`).
    static func categoryText(_ category: EhCategory) -> String {
        switch category {
        case .misc: "MISC"
        case .doujinshi: "DOUJINSHI"
        case .manga: "MANGA"
        case .artistCG: "ARTISTCG"
        case .gameCG: "GAMECG"
        case .imageSet: "IMAGESET"
        case .cosplay: "COSPLAY"
        case .asianPorn: "ASIANPORN"
        case .nonH: "NON-H"
        case .western: "WESTERN"
        default: "UNKNOWN"
        }
    }
}

/// SimpleRatingView: five 16dp stars 1dp apart; ceil(rating × 2) half steps
/// pick full, half and outline `v_star*_x16` (yellow_800).
struct EhSimpleRating: View {
    static let height: CGFloat = 16
    let rating: Float

    var body: some View {
        let halves = min(10, max(0, Int((rating * 2).rounded(.up))))
        // Five fixed stars, not a ForEach: a dynamic list of five views cost every card built
        // while a list scrolls more than the stars themselves.
        HStack(spacing: 1) {
            star(0, halves: halves)
            star(1, halves: halves)
            star(2, halves: halves)
            star(3, halves: halves)
            star(4, halves: halves)
        }
        .foregroundStyle(EhColor.ratingStar)
    }

    private func star(_ index: Int, halves: Int) -> some View {
        Image(index < halves / 2 ? "v_star_x16"
              : index == halves / 2 && halves % 2 == 1 ? "v_star_half_x16" : "v_star_outline_x16")
            .resizable()
            .frame(width: Self.height, height: Self.height)
    }
}

extension View {
    /// CardView.Reactive: `contentColorReactive` (its activated colour while checked),
    /// 2dp corners, 2dp elevation and a 2dp margin, plus CardView.Normal's compat padding
    /// (2.6 at the sides, 3.6 above and below) that keeps the shadow inside the item.
    func ehReactiveCard(activated: Bool = false) -> some View {
        background(activated ? EhColor.cardActivated : EhColor.card, in: RoundedRectangle(cornerRadius: 2))
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            .padding(.horizontal, 2 + EhSearchBarMetrics.compatPaddingH)
            .padding(.vertical, 2 + EhSearchBarMetrics.compatPaddingV)
    }
}

