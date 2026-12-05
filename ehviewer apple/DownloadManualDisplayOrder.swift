import Foundation

/// A local presentation permutation. Creation dates and queue records are
/// never rewritten. New/unknown records retain their natural slot.
struct DownloadManualDisplayOrder {
    static let storageKey = "downloads_manual_display_ids"
    static let enabledKey = "downloads_cover_drag_enabled"
    static let coordinateSpace = "downloads-cover-order"

    let saved: [Int64]

    init(data: Data) {
        saved = (try? JSONDecoder().decode([Int64].self, from: data)) ?? []
    }

    func applying(to natural: [Int64]) -> [Int64] {
        guard !saved.isEmpty else { return natural }
        let existing = Set(natural)
        var rankedSet = Set<Int64>()
        let ranked = saved.filter { existing.contains($0) && rankedSet.insert($0).inserted }
        var next = ranked.makeIterator()
        return natural.map { rankedSet.contains($0) ? (next.next() ?? $0) : $0 }
    }

    /// Rotate only the slots occupied by items on the validated page. Hidden
    /// filter members keep their positions in the complete library.
    static func moving(_ source: Int64, onto target: Int64,
                       in global: [Int64], visible: [Int64]) -> Data? {
        guard source != target, let from = visible.firstIndex(of: source),
              let to = visible.firstIndex(of: target) else { return nil }
        let visibleIDs = Set(visible)
        guard visibleIDs.count == visible.count,
              global.filter({ visibleIDs.contains($0) }) == visible else { return nil }
        var reordered = visible
        reordered.remove(at: from)
        reordered.insert(source, at: to)
        var next = reordered.makeIterator()
        let display = global.map { visibleIDs.contains($0) ? (next.next() ?? $0) : $0 }
        return try? JSONEncoder().encode(display)
    }
}
