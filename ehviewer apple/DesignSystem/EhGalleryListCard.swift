//
//  EhGalleryListCard.swift
//  ehviewer apple
//
//  Android `item_gallery_list.xml`: the CardView row that History, Favorites and
//  Downloads lay out (History includes it through `item_history.xml`).
//

import SwiftUI
import EhModels

struct EhGalleryListCard: View {
    let gallery: GalleryInfo
    var preferJpnTitle = false
    /// `pages` beside the language; History binds none (HistoryScene.onBindViewHolder).
    var pages: String? = nil
    var isDownloaded = false
    var isFavourited = false
    /// Checked in a selection: `contentColorReactive` activated.
    var isActivated = false

    /// `gallery_list_thumb_width` / `gallery_list_thumb_height`.
    static let thumbSize = CGSize(width: 80, height: 120)

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            EhCoverThumbnail(url: gallery.thumb, size: Self.thumbSize, cornerRadius: 0, contentMode: .fit)
                .accessibilityHidden(true)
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
                    EhStarRating(rating: Double(gallery.rating), starSize: 13, spacing: 1)
                        .padding(.bottom, 4)
                        .accessibilityLabel("评分 \(String(format: "%.1f", gallery.rating))")
                    Text(gallery.category.name)
                        .textCase(.uppercase)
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
                    HStack(spacing: 6) {
                        if isDownloaded {
                            Image(systemName: "arrow.down.circle.fill").font(.system(size: 13))
                                .accessibilityLabel("已下载")
                        }
                        if isFavourited {
                            Image(systemName: "heart.fill").font(.system(size: 13))
                                .accessibilityLabel("已收藏")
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
            .frame(height: Self.thumbSize.height)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ehReactiveCard(activated: isActivated)
        .contentShape(Rectangle())
    }
}

extension View {
    /// CardView.Reactive: `contentColorReactive` (its activated colour while checked),
    /// 2dp corners, 2dp elevation and a 2dp margin.
    func ehReactiveCard(activated: Bool = false) -> some View {
        background(activated ? EhColor.cardActivated : EhColor.card, in: RoundedRectangle(cornerRadius: 2))
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            .padding(2)
    }
}

/// Android's content tip: a large drawable above centred text, 228dp wide
/// (`tip` in ContentLayout, History and Downloads).
struct EhContentTip: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 96, weight: .light))
                .foregroundStyle(EhColor.textTertiary)
                .accessibilityHidden(true)
            // TextAppearance.AppCompat.Medium: 18sp, secondary text.
            Text(text)
                .font(.system(size: 18))
                .foregroundStyle(EhColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: 228)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
