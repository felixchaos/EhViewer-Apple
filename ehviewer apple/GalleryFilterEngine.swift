//
//  GalleryFilterEngine.swift
//  ehviewer apple
//
//  画廊过滤（对齐 Android EhFilter）
//
//  ⚠️ 这套规则此前**从来没有被应用过**：FilterView 能增删改查，记录也确实写进了
//  数据库，但整个项目里没有任何地方读它们——所以「屏蔽这个标签」点完之后，
//  被屏蔽的画廊照常出现在列表里。这个文件就是缺掉的那一半。
//
//  匹配语义逐条对齐 Android EhFilter：
//    标题     filter 文本（小写）是标题（小写）的子串
//    上传者   完全相等
//    标签     命名空间两边都有时必须相同；标签名必须完全相等
//    命名空间 标签的命名空间与 filter 完全相等
//    语言     画廊的 simpleLanguage 与 filter 相等（Android 无此项，是本端扩展）
//

import Foundation
import EhModels
import EhDatabase

/// Owns the last durable snapshot for settings and every live browse workspace.
@MainActor @Observable
final class GalleryFilterStore {
    static let shared = GalleryFilterStore(database: .shared)

    struct Snapshot {
        let revision: UInt64
        let rules: [FilterRecord]
    }

    private(set) var snapshot: Snapshot
    @ObservationIgnored private let commit: (EhDatabase.GalleryFilterMutation) throws -> [FilterRecord]

    convenience init(database: EhDatabase) {
        self.init(initialRules: (try? database.getAllFilters()) ?? [], commit: database.mutateGalleryFilters)
    }

    init(initialRules: [FilterRecord], commit: @escaping (EhDatabase.GalleryFilterMutation) throws -> [FilterRecord]) {
        snapshot = Snapshot(revision: 0, rules: initialRules)
        self.commit = commit
    }

    func apply(_ mutation: EhDatabase.GalleryFilterMutation) throws {
        let committed = try commit(mutation)
        snapshot = Snapshot(revision: snapshot.revision &+ 1, rules: committed)
    }

    /// Publishes rules another writer committed (导入数据).
    func reload(_ rules: [FilterRecord]) {
        snapshot = Snapshot(revision: snapshot.revision &+ 1, rules: rules)
    }

    func isTagBlocked(_ tag: String) -> Bool {
        let key = tag.trimmingCharacters(in: .whitespaces).lowercased()
        return snapshot.rules.contains {
            $0.enable && $0.mode == 2 && $0.text?.trimmingCharacters(in: .whitespaces).lowercased() == key
        }
    }
}

enum GalleryFilterEngine {
    static func apply(_ rules: [FilterRecord], to galleries: inout [GalleryInfo]) -> Int {
        let active = rules.filter(\.enable)
        guard !active.isEmpty else { return 0 }
        let before = galleries.count
        galleries.removeAll { gallery in active.contains { matches($0, gallery) } }
        return before - galleries.count
    }

    private static func matches(_ filter: FilterRecord, _ gallery: GalleryInfo) -> Bool {
        let text = filter.text?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        guard !text.isEmpty else { return false }

        switch filter.mode {
        case 0:
            return (gallery.title ?? "").lowercased().contains(text)
                || (gallery.titleJpn ?? "").lowercased().contains(text)
        case 1:
            return (gallery.uploader ?? "").lowercased() == text
        case 2:
            return (gallery.simpleTags ?? []).contains { Self.tagMatches($0.lowercased(), text) }
        case 3:
            return (gallery.simpleTags ?? []).contains { tag in
                guard let colon = tag.firstIndex(of: ":") else { return false }
                return tag[tag.startIndex..<colon].lowercased() == text
            }
        case 4:
            // 上传者标签：Android 用它挡「某上传者的某标签」，这里退化成上传者匹配
            return (gallery.uploader ?? "").lowercased() == text
        case 5:
            return (gallery.simpleLanguage ?? "").lowercased() == text
        default:
            return false
        }
    }

    /// 对齐 Android matchTag：命名空间两边都有时必须相同，标签名必须完全相等。
    /// 所以 `big ass` 能挡住 `female:big ass`，而 `female:big ass` 挡不住
    /// `male:big ass`。
    static func tagMatches(_ tag: String, _ filter: String) -> Bool {
        let (tagNS, tagName) = split(tag)
        let (filterNS, filterName) = split(filter)
        if let tagNS, let filterNS, tagNS != filterNS { return false }
        return tagName == filterName
    }

    private static func split(_ s: String) -> (String?, String) {
        guard let colon = s.firstIndex(of: ":") else { return (nil, s) }
        return (String(s[s.startIndex..<colon]), String(s[s.index(after: colon)...]))
    }
}
