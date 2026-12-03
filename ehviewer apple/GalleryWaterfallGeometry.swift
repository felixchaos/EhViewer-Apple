import CoreGraphics

/// Pixel-space geometry, independent of image loading and of the scrolling view.
/// Only visible placements need a cell; previous column assignments survive append.
nonisolated struct GalleryWaterfallGeometry {
    struct Placement: Equatable, Sendable {
        let item: Int
        let column: Int
        let frame: CGRect
    }

    private(set) var contentHeight: Int = 0
    var count: Int { itemLocations.count }
    private var itemLocations: [(column: Int, slot: Int)] = []
    private var columns: [[Placement]]
    private var columnEnds: [Int]
    private let spanWidth: Int
    private let leadingRemainder: Int
    private let edge: Int
    private let rightToLeft: Bool

    init(usableWidth: Int, columnCount: Int, edge: Int, rightToLeft: Bool = false) {
        let count = max(1, columnCount)
        let width = max(0, usableWidth)
        self.spanWidth = width / count
        self.leadingRemainder = rightToLeft ? width % count : 0
        self.edge = min(max(0, edge), max(0, (spanWidth - 1) / 2))
        self.rightToLeft = rightToLeft
        self.columns = Array(repeating: [], count: count)
        self.columnEnds = Array(repeating: 0, count: count)
    }

    static func aspect(width: Int, height: Int) -> Float {
        guard width > 0, height > 0 else { return 0.67 }
        return min(1.5, max(0.33, Float(width) / Float(height)))
    }

    @discardableResult
    mutating func append(width: Int, height: Int) -> Placement {
        // An empty column is shortest. Equal ends start on the reading edge.
        var column = rightToLeft ? columns.count - 1 : 0
        for index in columnEnds.indices {
            if columnEnds[index] < columnEnds[column]
                || (columnEnds[index] == columnEnds[column]
                    && (rightToLeft ? index > column : index < column)) {
                column = index
            }
        }
        let imageWidth = spanWidth - edge * 2
        let imageHeight = max(1, Int(Float(imageWidth) / Self.aspect(width: width, height: height)))
        let placement = Placement(item: count, column: column,
                                  frame: CGRect(x: leadingRemainder + column * spanWidth + edge,
                                                y: columnEnds[column] + edge,
                                                width: imageWidth, height: imageHeight))
        itemLocations.append((column, columns[column].count))
        columns[column].append(placement)
        columnEnds[column] += imageHeight + edge * 2
        contentHeight = max(contentHeight, columnEnds[column])
        return placement
    }

    func placement(at item: Int) -> Placement? {
        guard itemLocations.indices.contains(item) else { return nil }
        let location = itemLocations[item]
        return columns[location.column][location.slot]
    }

    /// Each column's frames are monotonic. Jump straight to the viewport
    /// instead of visiting every offscreen card when the user scrolls.
    func placements(in rect: CGRect) -> [Placement] {
        guard !rect.isEmpty else { return [] }
        var result: [Placement] = []
        for column in columns {
            var low = column.startIndex
            var high = column.endIndex
            while low < high {
                let mid = low + (high - low) / 2
                if column[mid].frame.maxY <= rect.minY {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            for index in low..<column.endIndex {
                let placement = column[index]
                if placement.frame.minY >= rect.maxY { break }
                if rect.intersects(placement.frame) { result.append(placement) }
            }
        }
        return result.sorted { $0.item < $1.item }
    }
}
