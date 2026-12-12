import Foundation

public enum DownloadMaintenanceError: Error, Equatable, Sendable {
    case directoryUnavailable
    case directoryChanged
    case libraryUnavailable
}

public struct DownloadCleanupPreview: Sendable {
    let root: DownloadDirectoryInventory.Root
    let candidates: [DownloadDirectoryInventory.Entry]
    public let allocatedBytes: Int64
    public var count: Int { candidates.count }
}

public struct DownloadCleanupResult: Equatable, Sendable {
    public internal(set) var deleted = 0
    public internal(set) var changed = 0
    public internal(set) var failed = 0
}

public struct DownloadInvalidCleanupResult: Equatable, Sendable {
    /// Empty folders removed plus incomplete downloads reset.
    public internal(set) var cleaned = 0
    public internal(set) var failed = 0
}

public struct DownloadRestoreResult: Equatable, Sendable {
    public internal(set) var restored = 0
    public internal(set) var unreadable = 0
    public internal(set) var failed = 0
}

/// Shared, non-mutating inventory for maintenance of download directories.
enum DownloadDirectoryInventory {
    struct Stamp: Equatable, Sendable {
        let volume: UInt64
        let node: UInt64
        let createdAt: Date?
        let modifiedAt: Date?

        func isSameDirectory(as other: Self) -> Bool {
            volume == other.volume && node == other.node && createdAt == other.createdAt
        }
    }

    struct Root: Sendable {
        let url: URL
        let stamp: Stamp

        init(_ url: URL) throws {
            guard let stamp = DownloadDirectoryInventory.stamp(of: url) else {
                throw DownloadMaintenanceError.directoryUnavailable
            }
            self.url = url
            self.stamp = stamp
        }

        func stillMatches(_ current: URL) -> Bool {
            guard current.path == url.path, let currentStamp = DownloadDirectoryInventory.stamp(of: current) else {
                return false
            }
            // A new child changes the root's modification time, not its identity.
            return stamp.isSameDirectory(as: currentStamp)
        }
    }

    struct Entry: Sendable {
        let url: URL
        let gid: Int64
        let stamp: Stamp

        var isUnchanged: Bool { DownloadDirectoryInventory.stamp(of: url) == stamp }
    }

    static func stamp(of item: URL) -> Stamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: item.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              let volume = attributes[.systemNumber] as? NSNumber,
              let node = attributes[.systemFileNumber] as? NSNumber else { return nil }
        return Stamp(volume: volume.uint64Value, node: node.uint64Value,
                     createdAt: attributes[.creationDate] as? Date, modifiedAt: attributes[.modificationDate] as? Date)
    }

    static func scan(_ root: Root) throws -> [Entry] {
        guard root.stillMatches(root.url) else { throw DownloadMaintenanceError.directoryChanged }
        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(at: root.url, includingPropertiesForKeys: nil,
                                                                    options: [.skipsHiddenFiles])
        } catch { throw DownloadMaintenanceError.directoryUnavailable }
        let entries: [Entry] = children.compactMap { child in
            let name = child.lastPathComponent
            // Negative IDs belong to locally imported galleries. Index them for
            // restoration, but do not include them in unregistered cleanup.
            let separator = name.dropFirst(name.first == "-" ? 1 : 0).firstIndex(of: "-")
            guard let separator, let gid = Int64(name[..<separator]), gid != 0,
                  let stamp = stamp(of: child) else { return nil }
            return Entry(url: child, gid: gid, stamp: stamp)
        }
        guard root.stillMatches(root.url) else { throw DownloadMaintenanceError.directoryChanged }
        return entries.sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }

    static func allocatedBytes(in candidates: [Entry]) -> Int64 {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey]
        var total: Int64 = 0
        for candidate in candidates where candidate.isUnchanged {
            guard let files = FileManager.default.enumerator(at: candidate.url, includingPropertiesForKeys: Array(keys))
            else { continue }
            for case let file as URL in files {
                guard let values = try? file.resourceValues(forKeys: keys) else { continue }
                if values.isSymbolicLink == true { files.skipDescendants(); continue }
                guard values.isRegularFile == true, let bytes = values.totalFileAllocatedSize, bytes >= 0 else { continue }
                let sum = total.addingReportingOverflow(Int64(bytes))
                total = sum.overflow ? Int64.max : sum.partialValue
            }
        }
        return total
    }
}
