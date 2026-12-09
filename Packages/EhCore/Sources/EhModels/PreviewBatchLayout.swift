import Foundation

/// Maps a zero-based gallery page to its server preview batch. The first
/// complete, contiguous batch is the width; the shorter last batch never is.
public struct PreviewBatchLayout: Equatable, Sendable {
    public let width: Int

    public init?<Positions: Collection>(firstBatch positions: Positions) where Positions.Element == Int {
        let width = positions.count
        guard width > 0, Set(positions) == Set(0..<width) else { return nil }
        self.width = width
    }

    public func batch(containing index: Int) -> Int? {
        guard index >= 0 else { return nil }
        return index / width
    }
}
