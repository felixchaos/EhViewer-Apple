/// Slice after search, filters, and sorting. The Android threshold is based
/// on the filtered collection, not the total number of stored downloads.
public struct DownloadPagination: Equatable, Sendable {
    public static let threshold = 500

    public let isPaginated: Bool
    public let index: Int
    public let pageCount: Int
    public let range: Range<Int>

    /// Up to five page buttons, centered when both sides have room.
    public var pageButtons: Range<Int> {
        let length = min(5, pageCount)
        let first = min(max(0, index - 2), pageCount - length)
        return first..<(first + length)
    }

    public init(count: Int, requestedPage: Int, pageSize: Int, enabled: Bool) {
        let count = max(0, count)
        let size = max(1, pageSize)
        isPaginated = enabled && count > Self.threshold
        pageCount = isPaginated ? 1 + (count - 1) / size : 1
        index = min(max(requestedPage, 0), pageCount - 1)
        let start = isPaginated ? size * index : 0
        let length = isPaginated ? min(size, count - start) : count
        range = start..<(start + length)
    }
}
