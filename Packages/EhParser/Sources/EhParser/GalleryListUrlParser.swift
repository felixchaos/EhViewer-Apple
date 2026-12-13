import Foundation
import EhModels

// MARK: - 画廊列表 URL 解析器 (对应 Android GalleryListUrlParser.java)

/// A gallery list URL of the three site hosts as the ListUrlBuilder Android opens a
/// GalleryListScene with (EhUrlOpener.parseUrl): `/` with its query (ListUrlBuilder.setQuery),
/// `/uploader/<name>` (MODE_UPLOADER), `/tag/<tag>` (MODE_TAG) and `/<category>` with its query.
/// Any other host or path is not a list (nil), so gallery and image page links fall through.
public enum GalleryListUrlParser {
    private static let validHosts: Set<String> = ["exhentai.org", "e-hentai.org", "lofi.e-hentai.org"]
    private static let pathUploader = "/uploader/"
    private static let pathTag = "/tag/"

    public static func parse(_ urlString: String) -> ListUrlBuilder? {
        guard let url = URLComponents(string: urlString), let scheme = url.scheme, !scheme.isEmpty,
              let host = url.host, validHosts.contains(host) else { return nil }
        let path = url.percentEncodedPath
        let query = url.percentEncodedQuery ?? ""
        if path == "/" || path.isEmpty {
            var builder = ListUrlBuilder()
            builder.setQuery(query)
            return builder
        } else if path.hasPrefix(pathUploader) {
            return keywordBuilder(path, prefix: pathUploader, mode: .uploader)
        } else if path.hasPrefix(pathTag) {
            return keywordBuilder(path, prefix: pathTag, mode: .tag)
        } else if path.hasPrefix("/") {
            // Integer.parseInt(path.substring(1)): the whole rest must be a number.
            guard let category = Int(path.dropFirst()) else { return nil }
            var builder = ListUrlBuilder()
            builder.setQuery(query)
            builder.category = category
            return builder
        }
        return nil
    }

    /// parseUploader / parseTag: the segment after the prefix up to the next `/`,
    /// URL-decoded (`+` is a space); an empty one is no list.
    private static func keywordBuilder(_ path: String, prefix: String, mode: ListUrlBuilder.Mode) -> ListUrlBuilder? {
        let rest = path.dropFirst(prefix.count)
        let segment = rest.firstIndex(of: "/").map { String(rest[..<$0]) } ?? String(rest)
        guard let keyword = ListUrlBuilder.formDecoded(segment), !keyword.isEmpty else { return nil }
        var builder = ListUrlBuilder()
        builder.mode = mode
        builder.keyword = keyword
        return builder
    }
}
