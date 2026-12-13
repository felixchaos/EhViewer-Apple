//
//  TagTranslationUtilTests.swift
//  ehviewer appleTests
//
//  TagTranslationUtil.getTagCN and the names it translates: saved bookmarks (BookmarksDraw)
//  and subscribed tags (UserTag.getName).
//

import Testing
import EhDatabase
@testable import ehviewer_apple

@MainActor
struct TagTranslationUtilTests {
    private let rows = [
        "n:female": "女性",
        "n:artist": "艺术家",
        "f:big breasts": "巨乳",
        "glasses": "眼镜",
    ]

    private func lookup(_ key: String) -> String? { rows[key] }

    @Test func tagCNTranslatesWhicheverHalfTheDatabaseKnows() {
        #expect(TagTranslationUtil.tagCN("female:big breasts", lookup: lookup) == "女性:巨乳")
        #expect(TagTranslationUtil.tagCN("f:big breasts", lookup: lookup) == "女性:巨乳")
        #expect(TagTranslationUtil.tagCN("artist:unknown name", lookup: lookup) == "艺术家:unknown name")
        #expect(TagTranslationUtil.tagCN("misc:glasses", lookup: lookup) == "misc:眼镜")
        #expect(TagTranslationUtil.tagCN("parody:none", lookup: lookup) == "parody:none")
        // Java's split drops a trailing empty part, so this is still two parts.
        #expect(TagTranslationUtil.tagCN("female:big breasts:", lookup: lookup) == "女性:巨乳")
        // Not exactly two parts.
        #expect(TagTranslationUtil.tagCN("a:b:c", lookup: lookup) == "a:b:c")
    }

    @Test func bookmarkNamesTranslateOnlyWithTagTranslationOn() {
        let tagged = QuickSearchRecord(name: "female:big breasts", keyword: "female:\"big breasts$\"")
        #expect(QuickSearchDrawerContent.title(tagged, translates: true, lookup: lookup) == "女性:巨乳")
        #expect(QuickSearchDrawerContent.title(tagged, translates: false, lookup: lookup) == "female:big breasts")
        // A name the user typed without a namespace stays as saved.
        let typed = QuickSearchRecord(name: "my glasses", keyword: "glasses")
        #expect(QuickSearchDrawerContent.title(typed, translates: true, lookup: lookup) == "my glasses")
    }
}
