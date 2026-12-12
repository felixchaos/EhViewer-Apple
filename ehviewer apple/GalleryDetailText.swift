//
//  GalleryDetailText.swift
//  ehviewer apple
//
//  Text rules shared by the detail scene, its rating dialog and the comments scene.
//

import SwiftUI
import EhModels
import EhDatabase

/// The rating word (GalleryDetailScene.getRatingText, strings `rating0`…`rating10`).
enum GalleryRatingText {
    static func word(_ rating: Float) -> String {
        let words = ["…", "快要窒息了", "瞎眼", "糟糕", "不行", "一般般", "还行", "不错", "很棒", "好极了", "根本把持不住"]
        // Math.round(rating * 2) outside 0...10 (an unrated -1) falls to `rating_none`.
        guard rating.isFinite else { return none }
        let index = Int((rating * 2).rounded())
        return words.indices.contains(index) ? words[index] : none
    }

    /// `rating_none`, untranslated.
    static let none = "(´_ゝ`)"

    /// `rating_text`: `%1$s (%2$.2f, %3$d)`.
    static func summary(_ rating: Float, count: Int) -> String {
        "\(word(rating)) (\(String(format: "%.2f", rating)), \(count))"
    }
}

/// Comment bodies arrive as HTML. Android renders them with `Html.fromHtml`; the plain text
/// keeps its line breaks and entities.
enum GalleryCommentText {
    static func plain(_ html: String) -> String {
        decode(html).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decode(_ html: String) -> String {
        html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static let anchor = try! NSRegularExpression(
        pattern: #"<a\s[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a\s*>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// The comments scene's text: Html.fromHtml's `<a href>` links, then the bare URLs that
    /// TextUrl.handleTextUrl links. A tap on a link opens it (GalleryCommentsScene.onItemClick).
    static func attributed(_ html: String) -> AttributedString {
        var result = AttributedString()
        var cursor = html.startIndex
        for match in anchor.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let whole = Range(match.range, in: html), let href = Range(match.range(at: 1), in: html),
                  let label = Range(match.range(at: 2), in: html) else { continue }
            result += linkified(decode(String(html[cursor..<whole.lowerBound])))
            var link = AttributedString(decode(String(html[label])))
            if let url = webURL(decode(String(html[href]))) { link.link = url }
            result += link
            cursor = whole.upperBound
        }
        result += linkified(decode(String(html[cursor...])))
        return trimmed(result)
    }

    private static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespaces)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private static func linkified(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        guard let detector else { return out }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let url = match.url, webURL(url.absoluteString) != nil,
                  let range = Range(match.range, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: out),
                  let upper = AttributedString.Index(range.upperBound, within: out) else { continue }
            out[lower..<upper].link = url
        }
        return out
    }

    private static func trimmed(_ text: AttributedString) -> AttributedString {
        var text = text
        while let first = text.characters.first, first.isWhitespace {
            text.removeSubrange(text.startIndex..<text.characters.index(after: text.startIndex))
        }
        while let last = text.characters.last, last.isWhitespace {
            text.removeSubrange(text.characters.index(before: text.endIndex)..<text.endIndex)
        }
        return text
    }

    /// `ReadableTime.getTimeAgo`: "3 小时前".
    static func timeAgo(_ date: Date, now: Date = .now) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

/// Android's comment blacklist: GalleryCommentsScene's 加入黑名单 stores the commenter in the
/// BlackList table (BlackListUtils.parseBlacklist), and GalleryDetailParser drops every comment
/// by a stored user. iOS keeps the same table (`EhDatabase` blackList: `getAllBlackList`,
/// `inBlackList`, `insertBlackList`, `deleteBlackList`), which 评论黑名单 in settings lists.
enum CommentBlacklist {
    /// Adds the commenter once, with the comment that prompted it (`angrywith`) and mode 1.
    static func block(_ comment: GalleryComment, now: Date = .now, database: EhDatabase = .shared) throws {
        try block(user: comment.user, angrywith: comment.comment, now: now, database: database)
    }

    /// BlackListActivity's 添加: the typed name, with `angrywith` "/手动添加/".
    static func block(user: String, angrywith: String = "/手动添加/", now: Date = .now,
                      database: EhDatabase = .shared) throws {
        guard !user.isEmpty, try !database.inBlackList(name: user) else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // TimeUtils.timeNow.
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss a"
        try database.insertBlackList(BlackListRecord(
            badgayname: user, angrywith: angrywith, addTime: formatter.string(from: now), mode: 1))
    }

    /// The stored entries, oldest first, as BlackListActivity lists them.
    static func entries(database: EhDatabase = .shared) -> [BlackListRecord] {
        (try? database.getAllBlackList()) ?? []
    }

    /// BlackListActivity's 删除.
    static func unblock(_ record: BlackListRecord, database: EhDatabase = .shared) throws {
        guard let id = record.id else { return }
        try database.deleteBlackList(id: id)
    }

    static func blockedUsers(database: EhDatabase = .shared) -> Set<String> {
        Set(((try? database.getAllBlackList()) ?? []).map(\.badgayname))
    }

    /// The list without blocked users' comments; `hasMore` is the server's and stays.
    static func visible(_ list: GalleryCommentList, blocked: Set<String>) -> GalleryCommentList {
        guard !blocked.isEmpty else { return list }
        return GalleryCommentList(comments: list.comments.filter { !blocked.contains($0.user) }, hasMore: list.hasMore)
    }

    static func visible(_ list: GalleryCommentList) -> GalleryCommentList {
        visible(list, blocked: blockedUsers())
    }
}
