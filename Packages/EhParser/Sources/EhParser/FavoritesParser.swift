import Foundation
import SwiftSoup
import EhModels

// MARK: - FavoritesParser (对应 Android FavoritesParser.java)
// 解析收藏页面，提取 10 个分类名称 + 计数、排序方式与首末页链接，然后委托 GalleryListParser 解析画廊列表

public enum FavoritesParser {

    /// 收藏解析结果
    public struct FavResult: Sendable {
        /// 10 个收藏分类名称
        public var catArray: [String]
        /// 10 个收藏分类计数
        public var countArray: [Int]
        /// 当前选中分类 (0-9, -1=全部)
        public var currentCat: Int
        /// 画廊列表结果
        public var galleryListResult: GalleryListResult
        /// searchnav 的「First」「Last」链接；不可用时为 nil (FavoritesParser.Result.firstHref/lastHref)
        public var firstHref: String?
        public var lastHref: String?
        /// 当前排序：`f` 按收藏时间，`p` 按上传时间 (EhConfig.ORDER_BY_FAV_TIME / ORDER_BY_PUB_TIME)
        public var favOrder: String?

        public init(
            catArray: [String] = Array(repeating: "", count: 10),
            countArray: [Int] = Array(repeating: 0, count: 10),
            currentCat: Int = -1,
            galleryListResult: GalleryListResult = GalleryListResult(),
            firstHref: String? = nil,
            lastHref: String? = nil,
            favOrder: String? = nil
        ) {
            self.catArray = catArray
            self.countArray = countArray
            self.currentCat = currentCat
            self.galleryListResult = galleryListResult
            self.firstHref = firstHref
            self.lastHref = lastHref
            self.favOrder = favOrder
        }
    }

    public enum ParseError: LocalizedError, Sendable {
        /// The page asks to sign in (FavoritesParser.java:52, `need_sign_in`).
        case needSignIn

        public var errorDescription: String? {
            switch self {
            case .needSignIn: return "需要登录"
            }
        }
    }

    /// 收藏计数正则: (123)
    private static let countPattern = try! NSRegularExpression(
        pattern: #"\((\d+)\)"#
    )

    /// 解析收藏页面
    public static func parse(_ html: String) throws -> FavResult {
        if html.contains("This page requires you to log on.</p>") {
            throw ParseError.needSignIn
        }
        let doc = try SwiftSoup.parse(html)
        var result = FavResult()

        // 收藏分类 (.fp)。Android 取 .ido 下的 11 个 .fp：前 10 个是分类，
        // 最后一个是「全部」；计数在 child(0)，名称在 child(2) (FavoritesParser.java:62-70)。
        let inIdo = try doc.select(".ido .fp")
        let fps = (inIdo.isEmpty() ? try doc.select(".fp") : inIdo).array()
        let allIsLast = fps.count == 11
        let categories = allIsLast ? Array(fps.prefix(10)) : Array(fps.dropFirst().prefix(10))

        for (catIndex, fp) in categories.enumerated() {
            let children = fp.children().array()
            if children.count >= 3 {
                result.catArray[catIndex] = (try? children[2].text())?
                    .trimmingCharacters(in: .whitespaces) ?? "Favorites \(catIndex)"
            } else {
                // 回退: 使用整个元素文本，移除末尾的 "(123)"
                let text = (try? fp.text()) ?? ""
                result.catArray[catIndex] = text
                    .replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }

            // 计数: child(0) 的数字，否则取文本中的 (N)
            if let first = children.first, let count = Int((try? first.text())?
                .trimmingCharacters(in: .whitespaces) ?? "") {
                result.countArray[catIndex] = count
            } else {
                let fpText = (try? fp.text()) ?? ""
                let range = NSRange(fpText.startIndex..., in: fpText)
                if let match = countPattern.firstMatch(in: fpText, range: range),
                   let countRange = Range(match.range(at: 1), in: fpText) {
                    result.countArray[catIndex] = Int(fpText[countRange]) ?? 0
                }
            }
        }

        // 当前选中的分类 (.fp.fps)
        if let selected = try doc.select(".fp.fps").first(),
           let index = try fps.firstIndex(where: { try $0.outerHtml() == selected.outerHtml() }) {
            if allIsLast {
                result.currentCat = index < 10 ? index : -1
            } else {
                result.currentCat = index > 0 ? index - 1 : -1
            }
        }

        if let searchNav = try doc.select(".searchnav").first() {
            result.firstHref = try link(in: searchNav, ids: ["ufirst", "uFirst"])
            result.lastHref = try link(in: searchNav, ids: ["ulast"])
            // 第一个 <select> 的选中项就是排序 (FavoritesParser.java:72-83)
            if let order = try searchNav.select("select").first()?.select("[selected]").first() {
                let value = try order.attr("value")
                result.favOrder = value.isEmpty ? nil : value
            }
        }

        // 委托 GalleryListParser 解析画廊列表
        result.galleryListResult = try GalleryListParser.parse(html)

        return result
    }

    /// A disabled First/Last is a <span> without href, which reads as no link.
    private static func link(in searchNav: Element, ids: [String]) throws -> String? {
        for id in ids {
            if let element = try searchNav.select("#\(id)").first() {
                let href = try element.attr("href")
                return href.isEmpty ? nil : href
            }
        }
        return nil
    }
}
