import Foundation
import ImageIO

/// Cheap encoded-file checks. Never decode a full original just to validate a transfer.
enum DownloadedImageIntegrity {
    private static let sampleLength = 64

    static func accepts(_ data: Data, response: HTTPURLResponse) -> Bool {
        // URLSession may transparently decompress a response. Compare lengths
        // only when the header measures the same bytes we received.
        let encoding = response.value(forHTTPHeaderField: "Content-Encoding")?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if (encoding == nil || encoding == "identity"),
           let raw = response.value(forHTTPHeaderField: "Content-Length"),
           let expected = Int64(raw.trimmingCharacters(in: .whitespacesAndNewlines)),
           expected != Int64(data.count) { return false }

        let complete = recognizedEnvelope(head: Array(data.prefix(sampleLength)),
                                          tail: Array(data.suffix(sampleLength)), count: Int64(data.count))
        guard complete != false, !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return hasImageMetadata(source)
    }

    static func acceptsFile(_ url: URL, count: Int) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        do {
            let head = try file.read(upToCount: sampleLength) ?? Data()
            try file.seek(toOffset: UInt64(max(0, count - sampleLength)))
            let tail = try file.read(upToCount: sampleLength) ?? Data()
            guard recognizedEnvelope(head: Array(head), tail: Array(tail), count: Int64(count)) != false,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
            return hasImageMetadata(source)
        } catch { return false }
    }

    private static func hasImageMetadata(_ source: CGImageSource) -> Bool {
        guard CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return false }
        return width.intValue > 0 && height.intValue > 0
    }

    private static func recognizedEnvelope(head: [UInt8], tail: [UInt8], count: Int64) -> Bool? {
        if head.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) {
            // Zero-length IEND chunk and its fixed CRC. ImageIO may expose
            // metadata on truncated PNG data, so metadata alone is not enough.
            return count >= 45 && tail.suffix(12).elementsEqual([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])
        }
        if head.starts(with: [0xFF, 0xD8, 0xFF]) {
            // Tolerate common trailing pad bytes while requiring an EOI marker.
            return count >= 4 && zip(tail, tail.dropFirst()).contains { $0 == 0xFF && $1 == 0xD9 }
        }
        if head.starts(with: [71, 73, 70, 56, 55, 97]) || head.starts(with: [71, 73, 70, 56, 57, 97]) {
            return count >= 14 && tail.last == 0x3B
        }
        if head.count >= 12, head.starts(with: [82, 73, 70, 70]),
           head[8..<12].elementsEqual([87, 69, 66, 80]) {
            let declared = (0..<4).reduce(Int64(0)) { $0 | Int64(head[4 + $1]) << (8 * $1) }
            return count == declared + 8
        }
        return nil
    }
}
