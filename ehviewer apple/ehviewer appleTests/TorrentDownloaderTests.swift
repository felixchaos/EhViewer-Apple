import Foundation
import EhModels
import Testing
@testable import ehviewer_apple

/// DownloadTorrentManager: the file, the messages the status dialog gets, and torrentList.
@MainActor
struct TorrentDownloaderTests {
    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func savesTheTorrentAndReportsProgressThenDone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data("d4:infod4:name4:teste".utf8)
        var requested: [URL] = []
        let downloader = TorrentDownloader(directory: root.appendingPathComponent("Torrent")) { url in
            requested.append(url)
            return bytes
        }
        let torrent = TorrentInfo(url: "https://ehtracker.invalid/get/1/abc.torrent", name: "Gallery: one/two", posted: "")
        var updates: [TorrentDownloadStatus] = []
        #expect(downloader.download(torrent) { updates.append($0) })
        #expect(updates.map(\.phase) == [.progress(0)])
        #expect(downloader.inFlight == [torrent.url])
        // torrentList: the same torrent cannot start twice while it downloads.
        #expect(!downloader.download(torrent) { updates.append($0) })
        await waitFor { updates.count == 2 }
        #expect(updates.map(\.phase) == [.progress(0), .finished])
        #expect(requested == [URL(string: torrent.url)!])
        #expect(downloader.inFlight.isEmpty)
        let file = try #require(updates.last?.file)
        // One file in the torrent folder, its name safe for one path component.
        #expect(file.lastPathComponent == "Gallery_ one_two.torrent")
        #expect(file.deletingLastPathComponent().lastPathComponent == "Torrent")
        #expect(try Data(contentsOf: file) == bytes)
        #expect(updates.last?.path.hasSuffix("Torrent/Gallery_ one_two.torrent") == true)

        // An existing file is done at once, without a request.
        var again: [TorrentDownloadStatus] = []
        #expect(downloader.download(torrent) { again.append($0) })
        #expect(again.map(\.phase) == [.finished])
        #expect(requested.count == 1)
    }

    @Test func aFailedRequestReportsItsURLAndWritesNothing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let downloader = TorrentDownloader(directory: root) { _ in throw URLError(.timedOut) }
        let torrent = TorrentInfo(url: "https://ehtracker.invalid/get/2/def.torrent", name: "Second", posted: "")
        var updates: [TorrentDownloadStatus] = []
        #expect(downloader.download(torrent) { updates.append($0) })
        await waitFor { updates.count == 2 }
        #expect(updates.map(\.phase) == [.progress(0), .failed])
        // onFailure sends the URL as the path.
        #expect(updates.last?.path == torrent.url)
        #expect(updates.last?.file == nil)
        #expect(!FileManager.default.fileExists(atPath: downloader.file(for: torrent).path))
        // 再试一次 may start it again.
        #expect(downloader.inFlight.isEmpty)
    }
}
