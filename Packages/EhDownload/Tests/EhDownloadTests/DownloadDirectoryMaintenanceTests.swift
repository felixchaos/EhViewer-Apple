import EhModels
import EhSpider
import Foundation
import Testing
@testable import EhDatabase
@testable import EhDownload

@Suite struct DownloadDirectoryMaintenanceTests {
    @Test func confirmedCleanupDoesNotIncludeAnUnpreviewedDirectory() async throws {
        let fixture = try Fixture()
        defer { fixture.finish() }
        let earlier = try fixture.folder("42-Earlier")
        let preview = try await fixture.manager.previewUnregisteredDownloadCleanup()
        #expect(preview.count == 1)
        let later = try fixture.folder("43-Later")

        let result = try await fixture.manager.cleanUnregisteredDownloads(preview)
        #expect(result.deleted == 1)
        #expect(result.changed == 0)
        #expect(result.failed == 0)
        #expect(!FileManager.default.fileExists(atPath: earlier.path))
        #expect(FileManager.default.fileExists(atPath: later.path))
    }

    @Test func replacedAndNewlyRegisteredFoldersSurviveTheOldConfirmation() async throws {
        let fixture = try Fixture()
        defer { fixture.finish() }
        let replace = try fixture.folder("42-Replace")
        let keep = try fixture.folder("43-Restore")
        try fixture.seedLegacyDownload(43, at: keep)
        let preview = try await fixture.manager.previewUnregisteredDownloadCleanup()
        #expect(preview.count == 2)
        try FileManager.default.moveItem(at: replace, to: fixture.temp.appendingPathComponent("original-42"))
        _ = try fixture.folder("42-Replace")
        _ = try await fixture.manager.restoreUnregisteredDownloads()

        let result = try await fixture.manager.cleanUnregisteredDownloads(preview)
        #expect(result.deleted == 0)
        #expect(result.changed == 2)
        #expect(FileManager.default.fileExists(atPath: replace.path))
        #expect(FileManager.default.fileExists(atPath: keep.path))
        #expect(try fixture.db.getDownload(gid: 43)?.state == DownloadManager.stateFinish)
    }

    @Test func samePathWithDifferentRootDoesNotInheritConsent() async throws {
        let fixture = try Fixture()
        defer { fixture.finish() }
        _ = try fixture.folder("42-Old")
        let preview = try await fixture.manager.previewUnregisteredDownloadCleanup()
        try FileManager.default.moveItem(at: fixture.root, to: fixture.temp.appendingPathComponent("original-root"))
        try FileManager.default.createDirectory(at: fixture.root, withIntermediateDirectories: false)
        let surviving = try fixture.folder("42-Old")

        await #expect(throws: DownloadMaintenanceError.directoryChanged) {
            try await fixture.manager.cleanUnregisteredDownloads(preview)
        }
        #expect(FileManager.default.fileExists(atPath: surviving.path))
    }

    @Test func legacyDownloadRestoresAndDamagedMetadataIsReportedWithoutChangingEitherFile() async throws {
        let fixture = try Fixture()
        defer { fixture.finish() }
        let good = try fixture.folder("43-Restore")
        let damaged = try fixture.folder("44-Damaged")
        let unmarked = try fixture.folder("45-NoMetadata")
        try fixture.seedLegacyDownload(43, at: good)
        let corrupted = Data("bad legacy header".utf8)
        let sidecar = damaged.appendingPathComponent(SpiderInfoFile.filename)
        try corrupted.write(to: sidecar)
        let sourceBytes = try Data(contentsOf: good.appendingPathComponent(SpiderInfoFile.filename))
        let originalImage = try Data(contentsOf: good.appendingPathComponent("00000001.png"))

        let result = try await fixture.manager.restoreUnregisteredDownloads()
        #expect(result.restored == 1)
        #expect(result.unreadable == 1)
        #expect(result.failed == 0)
        #expect(try Data(contentsOf: sidecar) == corrupted)
        #expect(FileManager.default.fileExists(atPath: unmarked.path))
        #expect(try Data(contentsOf: good.appendingPathComponent(SpiderInfoFile.filename)) == sourceBytes)
        #expect(try Data(contentsOf: good.appendingPathComponent("00000001.png")) == originalImage)
        #expect(try fixture.db.getDownload(gid: 43)?.state == DownloadManager.stateFinish)
        #expect(try fixture.db.getDownload(gid: 44) == nil)
    }

    /// 清空无效的下载项: empty folders go, an incomplete registered download loses its images
    /// and starts over, a complete one and an unregistered folder stay as they are.
    @Test func invalidDownloadCleanupResetsOnlyIncompleteRegisteredDownloads() async throws {
        let fixture = try Fixture()
        defer { fixture.finish() }
        let complete = GalleryInfo(gid: 50, token: "fixture", title: "Complete", pages: 1)
        let partial = GalleryInfo(gid: 51, token: "fixture", title: "Partial", pages: 2)
        for gallery in [complete, partial] {
            var task = DownloadTask(gallery: gallery, state: DownloadManager.stateFinish)
            task.downloadedPages = gallery.pages
            try fixture.db.insertDownload(DownloadTaskPersistence.record(for: task))
        }
        let completeFolder = try fixture.folder(DownloadManager.galleryDirectoryName(gid: 50, title: "Complete"))
        let partialFolder = try fixture.folder(DownloadManager.galleryDirectoryName(gid: 51, title: "Partial"))
        try fixture.seedLegacyDownload(50, at: completeFolder)
        try fixture.seedLegacyDownload(51, at: partialFolder)
        let empty = try fixture.folder("52-Empty")
        let unregistered = try fixture.folder("53-Unregistered")
        try fixture.seedLegacyDownload(53, at: unregistered)

        let result = try await fixture.manager.cleanInvalidDownloads()
        #expect(result.cleaned == 2)
        #expect(result.failed == 0)
        #expect(!FileManager.default.fileExists(atPath: empty.path))
        #expect(FileManager.default.fileExists(atPath: completeFolder.appendingPathComponent("00000001.png").path))
        #expect(!FileManager.default.fileExists(atPath: partialFolder.appendingPathComponent("00000001.png").path))
        #expect(FileManager.default.fileExists(atPath: partialFolder.appendingPathComponent(SpiderInfoFile.filename).path))
        #expect(FileManager.default.fileExists(atPath: unregistered.appendingPathComponent("00000001.png").path))
        #expect(try fixture.db.getDownload(gid: 50)?.state == DownloadManager.stateFinish)
        #expect(try fixture.db.getDownload(gid: 51)?.state == DownloadManager.stateNone)
        #expect(await fixture.manager.getTaskState(gid: 51) == DownloadManager.stateNone)

        let again = try await fixture.manager.cleanInvalidDownloads()
        #expect(again == DownloadInvalidCleanupResult())
    }

    private struct Fixture {
        let temp: URL
        let root: URL
        let db: EhDatabase
        let manager: DownloadManager

        init() throws {
            temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
            root = temp.appendingPathComponent("downloads", isDirectory: true)
            db = try EhDatabase(storageURL: temp.appendingPathComponent("fixture.sqlite"))
            manager = DownloadManager(database: db, directory: root)
        }

        func folder(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }

        func seedLegacyDownload(_ gid: Int64, at path: URL) throws {
            // V1 header with a page token, independent of the current writer.
            let header = "00000000\n\(gid)\nfixture\n1\n0\n1\n0 stub"
            try Data(header.utf8).write(to: path.appendingPathComponent(SpiderInfoFile.filename))
            let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aRmgAAAAASUVORK5CYII="))
            try png.write(to: path.appendingPathComponent("00000001.png"))
        }

        func finish() { try? FileManager.default.removeItem(at: temp) }
    }
}
