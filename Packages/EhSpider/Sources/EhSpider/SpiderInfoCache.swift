import Foundation
import EhModels

/// Android EhApplication.getSpiderInfoCache: `cache/spider_info`, 5 MB, one entry per gid.
/// The queen reads it after the download folder's `.ehviewer` and writes both after every
/// change, so a gallery's page-token table survives between reading sessions.
final class SpiderInfoCache: Sendable {
    static let shared: SpiderInfoCache? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return SpiderInfoCache(directory: caches.appendingPathComponent("spider_info", isDirectory: true))
    }()

    private let cache: SimpleDiskCache

    init(directory: URL, maxSize: Int = 5 * 1024 * 1024) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cache = SimpleDiskCache(directory: directory, maxSize: maxSize)
    }

    func read(gid: Int64) -> SpiderInfo? {
        guard let data = cache.getData(forKey: String(gid)), data.count <= SpiderInfoFile.maxFileSize,
              let text = String(data: data, encoding: .utf8) else { return nil }
        return SpiderInfo.deserialize(from: text)
    }

    func write(_ info: SpiderInfo) {
        cache.set(Data(info.serialize().utf8), forKey: String(info.gid))
    }
}
