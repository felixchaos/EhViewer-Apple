import Foundation

/// Android lists downloads by DownloadInfo.time, newest first (EhDB.getAllDownloadInfo,
/// DATE_DESC_COMPARATOR), and a cover drag reorders them by trading those times
/// (EhDB.moveDownloadInfo). The queue's own order stays the download order.
public enum DownloadTimeOrder {
    /// The default list: newest first; equal times keep the queue order.
    public static func newestFirst(_ tasks: [DownloadTask]) -> [DownloadTask] {
        tasks.enumerated().sorted { lhs, rhs in
            lhs.element.createdAt != rhs.element.createdAt
                ? lhs.element.createdAt > rhs.element.createdAt
                : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The rows between the drag's start and drop, in their new order: the dragged row
    /// moves to the drop position and the others shift by one (onMoveItem's remove/add).
    public static func moved(_ source: Int64, to target: Int64, in shown: [Int64]) -> [Int64]? {
        guard source != target, let from = shown.firstIndex(of: source),
              let to = shown.firstIndex(of: target) else { return nil }
        var range = Array(shown[min(from, to)...max(from, to)])
        range.removeAll { $0 == source }
        if from < to { range.append(source) } else { range.insert(source, at: 0) }
        return range
    }

    /// moveDownloadInfo: the times stay where they are in the list and the rows take them
    /// in their new order. Times are whole milliseconds (the database's precision), and a
    /// tie is broken by a millisecond so the order survives the next load.
    public static func times(for arrangement: [Int64], current: [Int64: Date]) -> [Int64: Date] {
        let rows = arrangement.filter { current[$0] != nil }
        var times = rows.compactMap { current[$0] }
            .map { ($0.timeIntervalSince1970 * 1000).rounded(.down) }
            .sorted(by: >)
        for index in times.indices.dropFirst() where times[index] >= times[index - 1] {
            times[index] = times[index - 1] - 1
        }
        return Dictionary(uniqueKeysWithValues: zip(rows, times.map { Date(timeIntervalSince1970: $0 / 1000) }))
    }

    /// Earlier versions kept a display permutation instead: its IDs fill the slots of its rows
    /// in the queue order, and rows it did not know keep their slots.
    public static func legacyArrangement(_ saved: [Int64], natural: [Int64]) -> [Int64] {
        let existing = Set(natural)
        var rankedSet = Set<Int64>()
        let ranked = saved.filter { existing.contains($0) && rankedSet.insert($0).inserted }
        var next = ranked.makeIterator()
        return natural.map { rankedSet.contains($0) ? (next.next() ?? $0) : $0 }
    }
}
