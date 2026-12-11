//
//  GalleryListSceneTitleTests.swift
//  ehviewer appleTests
//
//  The gallery list's SearchBar title follows GalleryListScene.getSuitableTitleForUrlBuilder.
//

import Testing
import EhModels
@testable import ehviewer_apple

struct GalleryListSceneTitleTests {
    private typealias Filters = GalleryListRequest.Filters

    @Test func plainListsUseTheirSourceName() {
        #expect(GalleryListSceneTitle.title(keyword: "", filters: Filters(), isWhatsHot: false) == "EhViewer")
        #expect(GalleryListSceneTitle.title(keyword: "", filters: .subscriptionSearch, isWhatsHot: false) == "订阅")
        #expect(GalleryListSceneTitle.title(keyword: "", filters: Filters(), isWhatsHot: true) == "热门")
    }

    @Test func keywordWinsOverModeExceptWhatsHot() {
        #expect(GalleryListSceneTitle.title(keyword: "female:glasses", filters: Filters(), isWhatsHot: false) == "female:glasses")
        #expect(GalleryListSceneTitle.title(keyword: "nurse", filters: .subscriptionSearch, isWhatsHot: false) == "nurse")
        #expect(GalleryListSceneTitle.title(keyword: "nurse", filters: Filters(), isWhatsHot: true) == "热门")
    }

    @Test func singleCategoryNamesItAndOtherwiseFallsBackToSearch() {
        var one = Filters(); one.category = EhCategory.manga.rawValue
        #expect(GalleryListSceneTitle.title(keyword: "", filters: one, isWhatsHot: false) == "manga")
        var two = Filters(); two.category = EhCategory.manga.rawValue | EhCategory.misc.rawValue
        #expect(GalleryListSceneTitle.title(keyword: "", filters: two, isWhatsHot: false) == "搜索")
        var rated = Filters(); rated.advanceSearch = 0; rated.minRating = 4
        #expect(GalleryListSceneTitle.title(keyword: "", filters: rated, isWhatsHot: false) == "搜索")
    }
}
