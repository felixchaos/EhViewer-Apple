import Foundation

// MARK: - 画廊页面 URL 解析器 (对应 Android GalleryPageUrlParser.java)

public enum GalleryPageUrlParser {

    /// 严格匹配: /s/{pToken}/{gid}-{page}
    private static let strictPattern = try! NSRegularExpression(
        pattern: #"https?://(?:exhentai\.org|e-hentai\.org|lofi\.e-hentai\.org)/s/([0-9a-f]{10})/(\d+)-(\d+)"#
    )

    /// 宽松匹配
    private static let loosePattern = try! NSRegularExpression(
        pattern: #"/s/([0-9a-f]{10})/(\d+)-(\d+)"#
    )

    // Preview HTML has historically accepted hex token lengths independently
    // of the standalone-link validator; only gallery-owned pages are usable.
    private static let previewPattern = try! NSRegularExpression(
        pattern: #"/s/([0-9a-f]+)/(\d+)-(\d+)"#
    )

    public static func previewTokens(in source: String, gallery: Int64, pageCount: Int) -> [Int: String] {
        let range = NSRange(source.startIndex..., in: source)
        var tokens: [Int: String] = [:]
        for match in previewPattern.matches(in: source, range: range) {
            guard let token = Range(match.range(at: 1), in: source),
                  let gid = Range(match.range(at: 2), in: source),
                  let page = Range(match.range(at: 3), in: source),
                  Int64(source[gid]) == gallery,
                  let number = Int(source[page]), number > 0,
                  pageCount <= 0 || number <= pageCount else { continue }
            tokens[number - 1] = String(source[token])
        }
        return tokens
    }

    /// 解析结果
    public struct Result: Sendable {
        public var gid: Int64
        public var pToken: String
        public var page: Int  // 0-based
    }

    /// 严格模式解析
    public static func parse(_ url: String) -> Result? {
        let range = NSRange(url.startIndex..., in: url)
        if let match = strictPattern.firstMatch(in: url, range: range),
           let pTokenRange = Range(match.range(at: 1), in: url),
           let gidRange = Range(match.range(at: 2), in: url),
           let pageRange = Range(match.range(at: 3), in: url),
           let gid = Int64(url[gidRange]),
           let page = Int(url[pageRange]) {
            return Result(gid: gid, pToken: String(url[pTokenRange]), page: page - 1) // 转为 0-based
        }
        return nil
    }

    /// 宽松模式解析
    public static func parseLoose(_ url: String) -> Result? {
        if let r = parse(url) { return r }

        let range = NSRange(url.startIndex..., in: url)
        if let match = loosePattern.firstMatch(in: url, range: range),
           let pTokenRange = Range(match.range(at: 1), in: url),
           let gidRange = Range(match.range(at: 2), in: url),
           let pageRange = Range(match.range(at: 3), in: url),
           let gid = Int64(url[gidRange]),
           let page = Int(url[pageRange]) {
            return Result(gid: gid, pToken: String(url[pTokenRange]), page: page - 1)
        }
        return nil
    }
}
