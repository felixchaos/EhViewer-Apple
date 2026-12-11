//
//  GalleryDetailText.swift
//  ehviewer apple
//
//  Text rules shared by the detail scene, its rating dialog and the comments scene.
//

import SwiftUI

/// Android `keyline_margin`: 16dp, 24dp at `values-sw600dp` (smallest width 600).
enum GalleryKeyline {
    static func margin(viewport: CGSize?) -> CGFloat {
        guard let viewport else { return 16 }
        return min(viewport.width, viewport.height) >= 600 ? 24 : 16
    }
}

/// The rating word (GalleryDetailScene.getRatingText, strings `rating0`…`rating10`).
enum GalleryRatingText {
    static func word(_ rating: Float) -> String {
        let words = ["…", "快要窒息了", "瞎眼", "糟糕", "不行", "一般般", "还行", "不错", "很棒", "好极了", "根本把持不住"]
        guard rating.isFinite else { return words[0] }
        let index = Int((rating * 2).rounded())
        return words[min(10, max(0, index))]
    }

    /// `rating_text`: `%1$s (%2$.2f, %3$d)`.
    static func summary(_ rating: Float, count: Int) -> String {
        "\(word(rating)) (\(String(format: "%.2f", rating)), \(count))"
    }
}

/// Comment bodies arrive as HTML. Android renders them with `Html.fromHtml`; the plain text
/// keeps its line breaks and entities.
enum GalleryCommentText {
    static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `ReadableTime.getTimeAgo`: "3 小时前".
    static func timeAgo(_ date: Date, now: Date = .now) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
