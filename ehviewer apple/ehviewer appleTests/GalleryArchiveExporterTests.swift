import Foundation
import EhSpider
import Testing
@testable import ehviewer_apple

@MainActor
struct GalleryArchiveExporterTests {
    @Test func sameTitleExportsRemainIndependentAndPreservePriorBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let left = root.appendingPathComponent("123-first", isDirectory: true)
        let right = root.appendingPathComponent("124-second", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        for (dir, value) in [(left, UInt8(7)), (right, UInt8(53))] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: value, count: 32).write(to: dir.appendingPathComponent("00000001.png"))
        }

        for name in [".ehviewer", "extra.txt", "cover.png", "00000003.png"] {
            try Data("synthetic non-page bytes".utf8).write(to: left.appendingPathComponent(name))
        }

        try Data(repeating: 17, count: 32).write(to: left.appendingPathComponent("00000002.jpg"))

        let first = try await GalleryArchiveExporter.exportZip(from: left, pageCount: 2, title: "Same title", stagingRoot: staging).url
        let before = try Data(contentsOf: first)
        let second = try await GalleryArchiveExporter.exportZip(from: right, pageCount: 1, title: "Same title", stagingRoot: staging).url
        let after = try Data(contentsOf: first)
        let other = try Data(contentsOf: second)
        #expect(first.lastPathComponent == second.lastPathComponent)
        #expect(first != second)
        #expect(before.starts(with: [0x50, 0x4b]))
        #expect(before.range(of: Data("00000001.png".utf8)) != nil)
        #expect(before.range(of: Data("00000002.jpg".utf8)) != nil)
        for name in [".ehviewer", "extra.txt", "cover.png", "00000003.png", "__MACOSX"] {
            #expect(before.range(of: Data(name.utf8)) == nil)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: first.deletingLastPathComponent().path) == [first.lastPathComponent])
        #expect(before == after)
        #expect(before != other)
    }

    @Test func archiveUsesTheSameRepairedOriginalAsTheOfflineReader() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = root.appendingPathComponent("pages", isDirectory: true)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        let truncated = pages.appendingPathComponent("00000001.jpg")
        let repaired = pages.appendingPathComponent("00000001.png")
        let original = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAE0lEQVR4nGMQWOAAQQwfGhQgCABDlAeB3NIycgAAAABJRU5ErkJggg=="))
        let bad = Data([0xFF, 0xD8, 0xFF, 0xAA])
        try bad.write(to: truncated)
        try original.write(to: repaired)

        #expect(SpiderInfoFile.getLocalImageURL(in: pages, pageIndex: 0) == repaired)
        let archive = try await GalleryArchiveExporter.exportZip(
            from: pages, pageCount: 1, title: "Recovered", stagingRoot: root.appendingPathComponent("out"))
        let data = try Data(contentsOf: archive.url)
        #expect(data.range(of: Data("00000001.png".utf8)) != nil)
        #expect(data.range(of: Data("00000001.jpg".utf8)) == nil)
        #expect(try Data(contentsOf: truncated) == bad)
        #expect(try Data(contentsOf: repaired) == original)
    }

    @Test func emptyArchiveDoesNotLeaveTemporaryFiles() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = root.appendingPathComponent("empty", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        await #expect(throws: GalleryArchiveExporter.ExportError.self) {
            try await GalleryArchiveExporter.exportZip(from: pages, pageCount: 1, title: "Empty", stagingRoot: staging)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.path).isEmpty)
    }

    #if os(iOS)
    @Test func lateCanceledArchiveCannotPresentOrDeleteAnotherWorkspacesSnapshot() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pages = root.appendingPathComponent("pages", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 32).write(to: pages.appendingPathComponent("00000001.png"))
        let late = try await GalleryArchiveExporter.exportZip(from: pages, pageCount: 1, title: "Same", stagingRoot: staging)
        let visible = try await GalleryArchiveExporter.exportZip(from: pages, pageCount: 1, title: "Same", stagingRoot: staging)
        let replacement = try await GalleryArchiveExporter.exportZip(from: pages, pageCount: 1, title: "Next", stagingRoot: staging)
        let home = DownloadArchiveSession()
        let other = DownloadArchiveSession()

        let started = AsyncStream<Void>.makeStream()
        var finish: CheckedContinuation<ExportedArchive, Error>?
        let retired = try #require(home.start(.airDrop) {
            try await withCheckedThrowingContinuation {
                finish = $0
                started.continuation.yield(())
            }
        })
        var readiness = started.stream.makeAsyncIterator()
        _ = await readiness.next()
        #expect(home.isPreparing)
        #expect(home.start(.share) { replacement } == nil)
        let second = try #require(other.start(.share) { visible })
        await second.value
        #expect(other.presentation?.id == visible.id)

        home.retire()
        let next = try #require(home.start(.share) { replacement })
        await next.value
        finish?.resume(returning: late)
        await retired.value
        #expect(home.presentation?.id == replacement.id)
        #expect(other.presentation?.id == visible.id)
        #expect(!FileManager.default.fileExists(atPath: late.url.path))
        #expect(FileManager.default.fileExists(atPath: visible.url.path))

        home.finishPresentation(late.id)
        #expect(home.presentation?.id == replacement.id)
        other.retire()
        #expect(FileManager.default.fileExists(atPath: visible.url.path), "A file already shown to the system must survive workspace close.")
    }

    @Test func retiredErrorDoesNotBecomeAnAlert() async throws {
        let pending = DownloadArchiveSession()
        let started = AsyncStream<Void>.makeStream()
        var finish: CheckedContinuation<ExportedArchive, Error>?
        let work = try #require(pending.start(.share) {
            try await withCheckedThrowingContinuation {
                finish = $0
                started.continuation.yield(())
            }
        })
        var readiness = started.stream.makeAsyncIterator()
        _ = await readiness.next()
        pending.retire()
        finish?.resume(throwing: GalleryArchiveExporter.ExportError.empty)
        await work.value
        #expect(!pending.isPreparing && pending.error == nil && pending.presentation == nil)
    }
    #endif
}
