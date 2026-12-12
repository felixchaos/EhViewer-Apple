import EhModels
import Foundation

/// Projection of the display order only; it never changes queue priority or persistence.
public struct DownloadListOrder: Hashable, Sendable {
    public enum Key: String, CaseIterable, Sendable {
        case queue, galleryID, created, rating, title, fileSize
    }

    public var key: Key = .queue
    public var ascending = true
    public init() {}

    public init(_ key: Key, ascending: Bool = true) {
        self.key = key
        // The queue order has no direction.
        self.ascending = key == .queue || ascending
    }

    /// Android's single 排序 radio list (menu/scene_download.xml `sort`): 默认, then each
    /// key ascending and descending.
    public static let choices: [Self] = [.init(.queue)] + Key.allCases.filter { $0 != .queue }
        .flatMap { [Self($0, ascending: true), Self($0, ascending: false)] }

    /// The radio item this order shows as checked.
    public var choice: Self { .init(key, ascending: ascending) }

    public func apply(to tasks: [DownloadTask], measuredSizes: [Int64: Int64]) -> [DownloadTask] {
        guard key != .queue else { return tasks }
        return tasks.enumerated().sorted { lhs, rhs in
            let a = lhs.element, b = rhs.element
            let result: ComparisonResult
            switch key {
            case .queue: return lhs.offset < rhs.offset
            case .galleryID: result = compare(a.gallery.gid, b.gallery.gid)
            case .created: result = compare(a.createdAt, b.createdAt)
            case .rating:
                let r = a.gallery.rating, s = b.gallery.rating
                if r.isFinite != s.isFinite { return r.isFinite }
                result = r.isFinite ? compare(r, s) : .orderedSame
            case .title:
                // DownloadListInfosExecutor: `title` with compareToIgnoreCase; no title goes last
                // in both directions.
                switch (a.gallery.title, b.gallery.title) {
                case let (.some(x), .some(y)): result = Self.compareIgnoringCase(x, y)
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): result = .orderedSame
                }
            case .fileSize:
                let sizeA = measuredSizes[a.gallery.gid], sizeB = measuredSizes[b.gallery.gid]
                switch (sizeA, sizeB) {
                case let (.some(x), .some(y)): result = compare(x, y)
                case (.some, .none): return true
                case (.none, .some): return false
                case (.none, .none): result = .orderedSame
                }
            }
            return result == .orderedSame ? lhs.offset < rhs.offset
                : result == (ascending ? .orderedAscending : .orderedDescending)
        }.map(\.element)
    }

    /// Java's String.compareToIgnoreCase: UTF-16 units folded to upper then lower case, no
    /// locale and no numeric runs ("Issue 10" before "Issue 2").
    static func compareIgnoringCase(_ a: String, _ b: String) -> ComparisonResult {
        func fold(_ unit: UInt16) -> UInt16 {
            guard let scalar = Unicode.Scalar(unit) else { return unit }
            let upper = String(scalar).uppercased()
            let lower = upper.lowercased()
            return lower.utf16.count == 1 ? lower.utf16.first! : unit
        }
        var x = a.utf16.makeIterator(), y = b.utf16.makeIterator()
        while true {
            switch (x.next(), y.next()) {
            case let (.some(c), .some(d)):
                let p = fold(c), q = fold(d)
                if p != q { return p < q ? .orderedAscending : .orderedDescending }
            case (.some, .none): return .orderedDescending
            case (.none, .some): return .orderedAscending
            case (.none, .none): return .orderedSame
            }
        }
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        if a < b { return .orderedAscending }
        if a > b { return .orderedDescending }
        return .orderedSame
    }
}

public enum DownloadListCategory: Hashable, Sendable {
    /// `localImport` is Android's 本地导入 kind: galleries imported from files
    /// (DownloadListInfosExecutor.filterLocalImport).
    case all, known(EhCategory), unknown, localImport

    public static let options: [Self] = [.all] + knownCategories.map(Self.known) + [.unknown, .localImport]
    private static let knownCategories: [EhCategory] = [
        .misc, .doujinshi, .manga, .artistCG, .gameCG, .imageSet, .cosplay, .asianPorn, .nonH, .western
    ]

    /// By category alone; an import has no site category, so `localImport` matches none.
    public func includes(_ category: EhCategory) -> Bool {
        switch self {
        case .all: return true
        case .known(let expected): return category == expected
        case .unknown: return !Self.knownCategories.contains(category)
        case .localImport: return false
        }
    }

    /// An import shows as 本地导入, never as a site category.
    public func includes(_ gallery: GalleryInfo) -> Bool {
        let imported = OfflineGallery.isImported(gid: gallery.gid, token: gallery.token)
        switch self {
        case .all: return true
        case .localImport: return imported
        case .known, .unknown: return !imported && includes(gallery.category)
        }
    }
}
