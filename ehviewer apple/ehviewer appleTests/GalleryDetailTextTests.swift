import EhModels
import Foundation
import Testing
@testable import ehviewer_apple

@MainActor
struct GalleryDetailTextTests {
    @Test func ratingWordsFollowRoundedHalfStarsAndFallBackOutsideTheRange() {
        #expect(GalleryRatingText.word(0) == "…")
        #expect(GalleryRatingText.word(1.5) == "糟糕")
        // Math.round(4.5) is 5: a half star rounds up, as Java rounds.
        #expect(GalleryRatingText.word(2.25) == "一般般")
        #expect(GalleryRatingText.word(5) == "根本把持不住")
        #expect(GalleryRatingText.word(-1) == "(´_ゝ`)")
        #expect(GalleryRatingText.word(.nan) == "(´_ゝ`)")
        #expect(GalleryRatingText.summary(4.25, count: 17) == "好极了 (4.25, 17)")
    }

    @Test func blockedUsersCommentsAreDroppedAndHasMoreIsKept() {
        let list = GalleryCommentList(comments: [
            GalleryComment(id: 1, user: "Neutral reader", comment: "kept"),
            GalleryComment(id: 2, user: "Blocked reader", comment: "dropped"),
            GalleryComment(id: 3, user: "Blocked reader", comment: "dropped too"),
        ], hasMore: true)
        let visible = CommentBlacklist.visible(list, blocked: ["Blocked reader"])
        #expect(visible.comments.map(\.id) == [1])
        #expect(visible.hasMore)
        #expect(CommentBlacklist.visible(list, blocked: []).comments.count == 3)
    }

    @Test func commentLinksComeFromAnchorsAndBareURLs() {
        let html = #"See <a href="https://e-hentai.org/g/1/abcdef0123/">this &amp; that</a><br>and https://example.org/x ok"#
        let text = GalleryCommentText.attributed(html)
        #expect(String(text.characters) == "See this & that\nand https://example.org/x ok")
        let links = text.runs.compactMap { run in run.link.map { ($0.absoluteString, String(text[run.range].characters)) } }
        #expect(links.count == 2)
        #expect(links.first?.0 == "https://e-hentai.org/g/1/abcdef0123/")
        #expect(links.first?.1 == "this & that")
        #expect(links.last?.1 == "https://example.org/x")
        #expect(GalleryCommentText.plain("&amp;lt;b&amp;gt;") == "&lt;b&gt;")
    }

    @Test func aDetailWithoutGidOrTokenCannotBeFound() async {
        let vm = GalleryDetailViewModel()
        await vm.loadDetail(gid: 0, token: "")
        #expect(vm.errorMessage == "找不到画廊")
        #expect(!vm.isLoading)
    }
}
