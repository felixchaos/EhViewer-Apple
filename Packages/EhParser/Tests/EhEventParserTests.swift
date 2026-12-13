import Foundation
import Testing
@testable import EhParser

@Suite("E-Hentai event pane")
struct EhEventParserTests {
    /// The daily event as news.php serves it (EhEventParse's sample).
    static let dawn = """
    <html><body><div id="newsouter"><div id="newsinner">
    <div id="eventpane" style="width:720px; height:80px; text-align:center !important">
        <p style="font-size:10pt; font-weight:bold; padding:0px; margin:6px auto 2px">It is the
            dawn of a new day!</p>
        <p style="padding:0px; margin:6px auto 2px">Reflecting on your journey so far, you find
            that you are a little wiser.</p>
        <p style="padding:0px; margin:6px auto 2px">You gain <strong>35</strong> EXP,
            <strong>7</strong> Credits!</p>
    </div></div></div></body></html>
    """

    @Test func newsPaneNeedsExactlyThreeChildren() throws {
        let pane = try #require(EhEventParser.newsEventPane(Self.dawn))
        #expect(pane.contains("dawn of a new day"))
        let twoLines = """
        <div id="eventpane"><p>One</p><p>Two</p></div>
        """
        #expect(EhEventParser.newsEventPane(twoLines) == nil)
        #expect(EhEventParser.newsEventPane("<div id='newsinner'></div>") == nil)
        // EhEventParse (gallery and home pages) takes any pane.
        #expect(EhEventParser.parse(twoLines) != nil)
    }

    @Test func messageLaysOutParagraphsLikeFromHtml() throws {
        let pane = try #require(EhEventParser.newsEventPane(Self.dawn))
        let message = EhEventParser.message(fromPaneHTML: pane)
        #expect(String(message.characters) == """
        It is the dawn of a new day!

        Reflecting on your journey so far, you find that you are a little wiser.

        You gain 35 EXP, 7 Credits!
        """)
        // <strong> is bold; the inline font-weight style is ignored, as fromHtml does.
        let bold = message.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
            .map { String(message[$0.range].characters) }
        #expect(bold == ["35", "7"])
    }

    @Test func linksBecomeTappableAndResolveAgainstTheSite() {
        let message = EhEventParser.message(fromPaneHTML: """
        <p>You have encountered a monster!</p><p><a href="https://hentaiverse.org/?s=Battle">Fight</a>
        or <a href="/news.php">read</a><br>later</p>
        """)
        #expect(String(message.characters) == "You have encountered a monster!\n\nFight or read\nlater")
        let links = message.runs.compactMap { run in run.link.map { ($0.absoluteString, String(message[run.range].characters)) } }
        #expect(links.map(\.0) == ["https://hentaiverse.org/?s=Battle", "https://e-hentai.org/news.php"])
        #expect(links.map(\.1) == ["Fight", "read"])
    }
}
