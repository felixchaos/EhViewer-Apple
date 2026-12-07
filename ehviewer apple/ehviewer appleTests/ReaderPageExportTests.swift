import Foundation
import Testing
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
@testable import ehviewer_apple

@MainActor
struct ReaderPageExportTests {
    private static let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==")!

    @Test func exportPreservesEncodedBytesAndUsesDetectedFormat() throws {
        let source = try #require(ReaderPageExport(bytes: Self.gif, gid: 43, page: 2))
        #expect(source.filename == "43-3.gif")
        #expect(source.type == .gif)
        #expect(source.bytes == Self.gif)
        #expect(ReaderPageExportDocument(source).bytes == Self.gif)
    }

    @Test func rejectNonImageAndUseDistinctRequestIdentities() throws {
        #expect(ReaderPageExport(bytes: Data("<html>error</html>".utf8), gid: 43, page: 2) == nil)
        #expect(ReaderPageExport(bytes: Self.gif, gid: 43, page: -1) == nil)
        let first = try #require(ReaderPageExport(bytes: Self.gif, gid: 43, page: 2))
        let second = try #require(ReaderPageExport(bytes: Self.gif, gid: 43, page: 2))
        #expect(first.filename == second.filename)
        #expect(first.id != second.id)
    }

    @Test func offlineFileLookupKeepsBytesAndRejectsExternalSymlink() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("download", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = directory.appendingPathComponent("00000001.jpg")
        let second = directory.appendingPathComponent("00000002.jpg")
        let outside = root.appendingPathComponent("unrelated.gif")
        try Self.gif.write(to: first)
        try Self.gif.write(to: outside)
        try FileManager.default.createSymbolicLink(at: second, withDestinationURL: outside)

        let data = await ReaderPageExport.readLocalPage(in: directory) { _ in first }
        #expect(data == Self.gif) // .jpg suffix is intentionally misleading.
        let denied = await ReaderPageExport.readLocalPage(in: directory) { _ in second }
        #expect(denied == nil)
    }

    @Test func modelLookupsStayOnTheRequestedPageAndNeverFetchARemoteURL() async throws {
        let model = ReaderViewModel()
        model.gid = 43
        model.totalPages = 3
        // This URL is deliberately not contacted even when the encoded cache is absent.
        model.imageURLs[2] = "https://example.invalid/fixture.jpg"
        let data = Self.gif
        model.cachedImages[2] = try #require(PlatformImage(data: data))
        let result = await model.pageExport(2) { gallery, index in
            #expect(gallery == 43)
            #expect(index == 2)
            return data
        }
        #expect(result?.bytes == data)
        let unavailable = await model.pageExport(2, cacheLookup: { _, _ in nil })
        #expect(unavailable == nil)
        let outOfRange = await model.pageExport(3, cacheLookup: { _, _ in
            Issue.record("Out-of-range export attempted a cache lookup.")
            return data
        })
        #expect(outOfRange == nil)
    }

    @Test func discardsCacheReadIfReaderChangedGalleryDuringLookup() async {
        let model = ReaderViewModel()
        model.gid = 43
        model.totalPages = 3
        let data = Self.gif
        let result = await model.pageExport(2) { _, _ in
            await MainActor.run { model.gid = 44 }
            return data
        }
        #expect(result == nil)
    }

    @Test func oneRequestOwnsFileUntilMatchingNativeCompletion() async throws {
        let session = ReaderPageExportSession()
        let source = try #require(ReaderPageExport(bytes: Self.gif, gid: 43, page: 2))
        let firstLoad = try #require(session.begin(page: 2, destination: .file, load: {
            #expect($0 == 2)
            return source
        }, unavailable: { Issue.record("Expected a source page.") }))
        #expect(session.begin(page: 1, destination: .file, load: { _ in nil }, unavailable: {}) == nil)
        await firstLoad.value
        let first = try #require(session.file)
        #expect(first.source.filename == "43-3.gif")
        session.dismissFilePresentation(first.id)
        #expect(session.file?.isPresented == false)
        #expect(session.file?.source.bytes == Self.gif)
        #expect(session.begin(page: 1, destination: .file, load: { _ in nil }, unavailable: {}) == nil)
        #expect(session.finishFile(first.id))

        let secondLoad = try #require(session.begin(page: 1, destination: .file, load: { page in
            ReaderPageExport(bytes: Self.gif, gid: 43, page: page)
        }, unavailable: { Issue.record("Expected a source page.") }))
        await secondLoad.value
        let second = try #require(session.file)
        session.dismissFilePresentation(first.id)
        #expect(!session.finishFile(first.id))
        #expect(session.file?.isPresented == true)
        #expect(session.file?.source.filename == "43-2.gif")
        #expect(session.finishFile(second.id))
        #expect(session.file == nil)
    }

    @Test func closingAReaderDoesNotPublishLateBytesOrAffectAnotherReader() async throws {
        let first = ReaderPageExportSession()
        let other = ReaderPageExportSession()
        let source = try #require(ReaderPageExport(bytes: Self.gif, gid: 43, page: 2))
        let entered = AsyncStream<Void>.makeStream()
        var release: CheckedContinuation<Void, Never>?
        let old = try #require(first.begin(page: 2, destination: .file, load: { _ in
            await withCheckedContinuation {
                release = $0
                entered.continuation.yield(())
            }
            return source
        }, unavailable: { Issue.record("Retired work published a failure.") }))
        var startup = entered.stream.makeAsyncIterator()
        _ = await startup.next()
        first.retire()
        let reopened = try #require(first.begin(page: 1, destination: .file, load: { page in
            ReaderPageExport(bytes: Self.gif, gid: 43, page: page)
        }, unavailable: {}))
        let otherWork = try #require(other.begin(page: 2, destination: .file, load: { _ in source }, unavailable: {}))
        release?.resume()
        await old.value
        await reopened.value
        await otherWork.value
        #expect(first.file?.source.filename == "43-2.gif")
        #expect(other.file?.source.filename == "43-3.gif")
        first.retire()
        #expect(first.file == nil)
        #expect(other.file?.isPresented == true)
    }

    #if os(iOS)
    @Test func shareAndFilesCannotPresentAtTheSameTime() async throws {
        let session = ReaderPageExportSession()
        let source = try #require(ReaderPageExport(bytes: Self.gif, gid: 43, page: 2))
        let task = try #require(session.begin(page: 2, destination: .share, load: { _ in source }, unavailable: {}))
        await task.value
        #expect(session.share?.id == source.id)
        #expect(session.begin(page: 1, destination: .file, load: { _ in nil }, unavailable: {}) == nil)
        session.finishShare(UUID())
        #expect(session.share?.id == source.id)
        session.finishShare(source.id)
        #expect(session.share == nil)
        var reportedUnavailable = false
        let missing = try #require(session.begin(page: 1, destination: .file, load: { _ in nil },
                                                 unavailable: { reportedUnavailable = true }))
        await missing.value
        #expect(reportedUnavailable)
        #expect(session.file == nil)
    }
    #endif
}
