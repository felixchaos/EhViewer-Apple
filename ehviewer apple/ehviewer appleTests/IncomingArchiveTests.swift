import Foundation
import EhDownload
import EhModels
import Testing
@testable import ehviewer_apple

/// GalleryActivity's ACTION_VIEW: which incoming URLs are archives the reader opens, and how
/// a file already imported is found again.
@MainActor
struct IncomingArchiveTests {
    @Test func acceptsOnlyLocalZipAndCbzFiles() {
        #expect(IncomingArchiveInbox.accepts(URL(fileURLWithPath: "/tmp/Atlas.zip")))
        #expect(IncomingArchiveInbox.accepts(URL(fileURLWithPath: "/tmp/Atlas.CBZ")))
        #expect(IncomingArchiveInbox.accepts(URL(fileURLWithPath: "/private/var/mobile/Documents/Inbox/a b.cbz")))
        // RAR and 7z have no reader on iOS; a gallery link is not a file.
        #expect(!IncomingArchiveInbox.accepts(URL(fileURLWithPath: "/tmp/Atlas.rar")))
        #expect(!IncomingArchiveInbox.accepts(URL(fileURLWithPath: "/tmp/Atlas.7z")))
        #expect(!IncomingArchiveInbox.accepts(URL(fileURLWithPath: "/tmp/Atlas.zip", isDirectory: true)))
        #expect(!IncomingArchiveInbox.accepts(URL(string: "https://e-hentai.org/g/1/abc/Atlas.zip")!))
        #expect(!IncomingArchiveInbox.accepts(URL(fileURLWithPath: "/tmp/zip")))
    }

    @Test func inboxHoldsTheLatestArchiveUntilTaken() {
        let inbox = IncomingArchiveInbox()
        #expect(!inbox.submit(URL(string: "ehviewer://open")!))
        #expect(inbox.pending == nil)
        let first = URL(fileURLWithPath: "/tmp/first.zip")
        let second = URL(fileURLWithPath: "/tmp/second.cbz")
        #expect(inbox.submit(first))
        #expect(inbox.submit(second))
        #expect(inbox.take() == second)
        #expect(inbox.pending == nil)
        #expect(inbox.take() == nil)
    }

    @Test func findsTheDownloadImportedFromTheSameFile() throws {
        let suite = "IncomingArchiveTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = URL(fileURLWithPath: "/private/var/mobile/Library/Shared/Atlas.cbz")
        DownloadsImportSources.record(file, for: -42, in: defaults)
        let imported = DownloadTask(gallery: GalleryInfo(gid: -42, token: "offline-import-v1", title: "Atlas", pages: 2))
        let other = DownloadTask(gallery: GalleryInfo(gid: 7, token: "t", title: "Other", pages: 3))
        #expect(LocalArchiveImport.existingImport(of: file, among: [other, imported], defaults: defaults)?.gid == -42)
        // Removed from 下载, it is imported again.
        #expect(LocalArchiveImport.existingImport(of: file, among: [other], defaults: defaults) == nil)
        #expect(LocalArchiveImport.existingImport(of: URL(fileURLWithPath: "/tmp/Atlas.cbz"), among: [imported],
                                                  defaults: defaults) == nil)
    }

    @Test func onlyTheSystemsInboxCopyIsRemovedAfterImport() {
        let documents = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/X/Documents", isDirectory: true)
        #expect(LocalArchiveImport.isInboxCopy(documents.appendingPathComponent("Inbox/Atlas.cbz"), documents: documents))
        #expect(!LocalArchiveImport.isInboxCopy(documents.appendingPathComponent("Atlas.cbz"), documents: documents))
        #expect(!LocalArchiveImport.isInboxCopy(documents.appendingPathComponent("InboxOther/Atlas.cbz"),
                                                documents: documents))
        #expect(!LocalArchiveImport.isInboxCopy(URL(fileURLWithPath: "/private/var/mobile/Library/Atlas.cbz"),
                                                documents: documents))
    }
}
