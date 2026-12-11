//
//  GalleryListSceneTitle.swift
//  ehviewer apple
//
//  The SearchBar title of a gallery list, as GalleryListScene computes it
//  (getSuitableTitleForUrlBuilder with appName = true, falling back to 搜索;
//  docs/android-spec/gallery-list.md §A.2).
//

import Foundation
import EhModels

nonisolated enum GalleryListSceneTitle {
    static func title(keyword: String, filters: GalleryListRequest.Filters, isWhatsHot: Bool) -> String {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = filters.category > 0 ? filters.category : 0
        let plain = category == 0 && keyword.isEmpty && filters.advanceSearch == -1
            && filters.minRating == -1 && filters.pageFrom == -1 && filters.pageTo == -1
        if isWhatsHot || filters.mode == .whatsHot { return "热门" }
        if filters.mode == .normal && plain { return "EhViewer" }
        if filters.mode == .subscription && plain { return "订阅" }
        if !keyword.isEmpty { return keyword }
        if category.nonzeroBitCount == 1, let name = categoryName(category) { return name }
        return "搜索"
    }

    /// EhUtils.getCategory: the lowercase names the list badge also uses.
    static func categoryName(_ category: Int) -> String? {
        switch category {
        case EhCategory.misc.rawValue: "misc"
        case EhCategory.doujinshi.rawValue: "doujinshi"
        case EhCategory.manga.rawValue: "manga"
        case EhCategory.artistCG.rawValue: "artistcg"
        case EhCategory.gameCG.rawValue: "gamecg"
        case EhCategory.imageSet.rawValue: "imageset"
        case EhCategory.cosplay.rawValue: "cosplay"
        case EhCategory.asianPorn.rawValue: "asianporn"
        case EhCategory.nonH.rawValue: "non-h"
        case EhCategory.western.rawValue: "western"
        default: nil
        }
    }
}
