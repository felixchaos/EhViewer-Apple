import Foundation
import SwiftSoup
import EhModels

// MARK: - EhEventParser (对应 Android EhEventParse.java / EhNewsDetail.getEventPane)
// 站点事件栏 #eventpane：每日「新的一天」奖励、HentaiVerse 遭遇战等。

public enum EhEventParser {

    /// EhEventParse.parse: the inner HTML of `#eventpane` on any page (gallery detail,
    /// home.php). Android shows every pane it finds.
    public static func parse(_ body: String) -> String? {
        guard let doc = try? SwiftSoup.parse(body),
              let eventPane = try? doc.select("#eventpane").first()
        else {
            return nil
        }

        let html = try? eventPane.html()
        guard let result = html, !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return result
    }

    /// EhNewsDetail.getEventPane: news.php's pane counts only when it has exactly three
    /// children (the heading and two lines of the daily event); anything else is no event.
    public static func newsEventPane(_ body: String) -> String? {
        guard let doc = try? SwiftSoup.parse(body),
              let eventPane = try? doc.getElementById("eventpane"),
              eventPane.children().size() == 3,
              let html = try? eventPane.html()
        else { return nil }
        return html
    }

    /// `Html.fromHtml` for the event dialog's message: paragraphs apart by a blank line,
    /// `<br>` a line break, `<b>`/`<strong>` bold, `<i>`/`<em>` italic and `<a href>` links
    /// (LinkMovementMethod makes them tappable). Inline `style` is ignored, as fromHtml does.
    /// Relative links resolve against `base`.
    public static func message(fromPaneHTML html: String,
                               base: URL? = URL(string: "https://e-hentai.org/")) -> AttributedString {
        guard let body = try? SwiftSoup.parseBodyFragment(html).body() else { return AttributedString() }
        var builder = SpannedBuilder(base: base)
        builder.appendChildren(of: body, style: .init())
        return builder.finish()
    }
}

/// Builds the spanned text the way Android's HtmlToSpannedConverter lays out blocks.
private struct SpannedBuilder {
    struct Style {
        var bold = false
        var italic = false
        var link: URL?
    }

    let base: URL?
    private var output = AttributedString()
    /// Line breaks owed before the next text (a block's margins collapse, as fromHtml's do).
    private var pendingBreaks = 0
    private var atLineStart = true

    init(base: URL?) {
        self.base = base
    }

    private static let paragraphBlocks: Set<String> = ["p", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6"]
    private static let lineBlocks: Set<String> = ["div", "li", "ul", "ol", "table", "tr"]

    mutating func appendChildren(of element: Element, style: Style) {
        for node in element.getChildNodes() {
            if let text = node as? TextNode {
                appendText(text.getWholeText(), style: style)
            } else if let child = node as? Element {
                appendElement(child, style: style)
            }
        }
    }

    private mutating func appendElement(_ element: Element, style: Style) {
        let tag = element.tagName().lowercased()
        var inner = style
        switch tag {
        case "br":
            appendBreak()
            return
        case "b", "strong":
            inner.bold = true
        case "i", "em", "cite", "dfn":
            inner.italic = true
        case "a":
            if let href = try? element.attr("href"), !href.isEmpty {
                inner.link = URL(string: href, relativeTo: base)?.absoluteURL
            }
        case "script", "style", "img":
            return
        default:
            break
        }
        let breaks = Self.paragraphBlocks.contains(tag) ? 2 : Self.lineBlocks.contains(tag) ? 1 : 0
        if breaks > 0 { requestBreaks(breaks) }
        appendChildren(of: element, style: inner)
        if breaks > 0 { requestBreaks(breaks) }
    }

    private mutating func requestBreaks(_ count: Int) {
        guard !output.characters.isEmpty else { return }
        pendingBreaks = max(pendingBreaks, count)
    }

    private mutating func appendBreak() {
        flushBreaks()
        output.append(AttributedString("\n"))
        atLineStart = true
    }

    private mutating func flushBreaks() {
        guard pendingBreaks > 0 else { return }
        trimTrailingWhitespace()
        if !output.characters.isEmpty {
            output.append(AttributedString(String(repeating: "\n", count: pendingBreaks)))
        }
        pendingBreaks = 0
        atLineStart = true
    }

    /// HTML whitespace: runs collapse to one space; none at the start of a line.
    private mutating func appendText(_ raw: String, style: Style) {
        var collapsed = ""
        var lastWasSpace = false
        for character in raw {
            if character.isWhitespace {
                if !lastWasSpace { collapsed.append(" ") }
                lastWasSpace = true
            } else {
                collapsed.append(character)
                lastWasSpace = false
            }
        }
        if collapsed.allSatisfy({ $0 == " " }) {
            // Whitespace between blocks owes nothing; inside a line it is one space.
            if !atLineStart && pendingBreaks == 0 && !collapsed.isEmpty, output.characters.last != " " {
                output.append(AttributedString(" "))
            }
            return
        }
        flushBreaks()
        if atLineStart || output.characters.last == " " {
            collapsed = String(collapsed.drop { $0 == " " })
        }
        var piece = AttributedString(collapsed)
        var intent: InlinePresentationIntent = []
        if style.bold { intent.insert(.stronglyEmphasized) }
        if style.italic { intent.insert(.emphasized) }
        if !intent.isEmpty { piece.inlinePresentationIntent = intent }
        if let link = style.link { piece.link = link }
        output.append(piece)
        atLineStart = false
    }

    private mutating func trimTrailingWhitespace() {
        while let last = output.characters.last, last.isWhitespace {
            output.removeSubrange(output.characters.index(before: output.endIndex)..<output.endIndex)
        }
    }

    mutating func finish() -> AttributedString {
        // fromHtml ends on the last paragraph's margin; the dialog has its own padding.
        trimTrailingWhitespace()
        return output
    }
}
