import EhCookie
import Foundation
import ImageIO
import Testing
@testable import ehviewer_apple

@MainActor
struct AccountProfileStoreTests {
    private final class Session {
        var member: String?
        var response: String?
        var failure = false
        var revision = 0
    }

    @Test func requiresBothNonemptyAuthenticationCookies() {
        let id = EhCookieManager.keyIPBMemberId
        let hash = EhCookieManager.keyIPBPassHash
        #expect(AccountProfileStore.memberID(in: [:]) == nil)
        #expect(AccountProfileStore.memberID(in: [id: "52"]) == nil)
        #expect(AccountProfileStore.memberID(in: [id: "52", hash: ""]) == nil)
        #expect(AccountProfileStore.memberID(in: [id: "52", hash: "fixture"]) == "52")
    }

    @Test func resolvesCookieUsernameWithoutBorrowingAnotherAccountsData() async throws {
        let suite = "AccountProfileStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = URL.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        let session = Session()
        let files = AccountAvatarFiles(directory: directory)
        let profile = AccountProfileStore(defaults: defaults, files: files,
                                          currentMemberID: { session.member },
                                          fetchName: { _ in session.response })
        #expect(!profile.isSignedIn)
        #expect(profile.displayTitle == "未登录")

        session.member = "52"
        profile.synchronize()
        profile.rememberLoginName("  login-a  ", for: "52")
        let png = try AccountAvatarFiles.normalize(Self.samplePNG)
        try profile.setAvatar(png, for: "52")
        #expect(profile.nameState == .resolved("login-a"))
        #expect(profile.avatar == png)

        session.member = "53"
        profile.beginImportedSession()
        #expect(profile.avatar == nil)
        #expect(profile.nameState == .unavailable)
        session.response = "account-b"
        await profile.refreshName()
        #expect(profile.nameState == .resolved("account-b"))

        // A delayed editor belonging to account A cannot write account B.
        try profile.setAvatar(png, for: "52")
        #expect(profile.avatar == nil)

        session.member = "52"
        profile.synchronize()
        #expect(profile.avatar == png)
        #expect(profile.nameState == .resolved("login-a"))
        try profile.resetAvatar(for: "52")
        #expect(files.load(for: "52") == nil)

        session.member = nil
        profile.signOut()
        #expect(!profile.isSignedIn)
        #expect(profile.displayTitle == "未登录")
    }

    @Test func aLateLookupCannotPublishAcrossAccounts() async throws {
        let suite = "AccountProfileLookupTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = Session()
        session.member = "52"
        let mock = AsyncStream<Void>.makeStream()
        let started = AsyncStream<Void>.makeStream()
        let local = AccountProfileStore(
            defaults: defaults,
            files: AccountAvatarFiles(directory: URL.temporaryDirectory.appendingPathComponent(suite)),
            currentMemberID: { session.member }
        ) { id in
            if id == "52" {
                started.continuation.yield(())
                for await _ in mock.stream { break }
                return "old"
            }
            throw URLError(.userAuthenticationRequired)
        }
        let lookup = Task { await local.refreshName() }
        var iter = started.stream.makeAsyncIterator()
        _ = await iter.next()
        session.member = "53"
        local.beginImportedSession()
        await local.refreshName()
        mock.continuation.yield(())
        await lookup.value
        #expect(local.memberID == "53")
        #expect(local.nameState == .failed)
        #expect(local.displayTitle == "用户名不可用")
    }

    private final class DelayedImage {
        let entered = AsyncStream<Void>.makeStream()
        private var pending: CheckedContinuation<Data, Error>?

        func decode() async throws -> Data {
            try await withCheckedThrowingContinuation {
                pending = $0
                entered.continuation.yield(())
            }
        }

        func waitForDecode() async {
            var values = entered.stream.makeAsyncIterator()
            _ = await values.next()
        }

        func finish(_ outcome: Result<Data, Error>) {
            pending?.resume(with: outcome)
            pending = nil
        }
    }

    @Test func avatarOrderSurvivesRemoveAccountRoundTripAndCredentialRevision() async throws {
        let suite = "AvatarOrderTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = URL.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let session = Session()
        session.member = "52"
        let files = AccountAvatarFiles(directory: directory)
        let store = AccountProfileStore(defaults: defaults, files: files, currentMemberID: { session.member },
                                       captureSessionCheck: {
            let captured = session.revision
            return { session.revision == captured }
        }, fetchName: { _ in nil })
        let png = try AccountAvatarFiles.normalize(Self.samplePNG)
        try store.setAvatar(png, for: "52")

        let pendingWrite = try #require(store.beginAvatarImport(for: "52"))
        let priorEditor = LocalAppearanceImageImport()
        let slow = DelayedImage()
        let pending = priorEditor.load(pendingWrite, decode: slow.decode)
        await slow.waitForDecode()
        // A different editor removes the avatar while the decoder is suspended.
        try store.resetAvatar(for: "52")
        slow.finish(.success(png))
        await pending.value
        #expect(store.avatar == nil && files.load(for: "52") == nil)
        #expect(priorEditor.failure == nil)
        try pendingWrite.commit(png) // The store independently rejects stale writers.
        #expect(files.load(for: "52") == nil)

        let beforeRelogin = try #require(store.beginAvatarImport(for: "52"))
        session.revision += 1
        try beforeRelogin.commit(png)
        #expect(!beforeRelogin.isCurrent())
        #expect(store.avatar == nil)

        let beforeSwitch = try #require(store.beginAvatarImport(for: "52"))
        session.member = "53"
        store.synchronize()
        session.member = "52"
        store.synchronize()
        try beforeSwitch.commit(png)
        #expect(store.avatar == nil)

        let outdated = try #require(store.beginAvatarImport(for: "52"))
        let failing = DelayedImage()
        let oldFailure = priorEditor.load(outdated, decode: failing.decode)
        await failing.waitForDecode()
        let newer = try #require(store.beginAvatarImport(for: "52"))
        let nextEditor = LocalAppearanceImageImport()
        await nextEditor.load(newer) { png }.value
        failing.finish(.failure(AccountAvatarFiles.ImportError.invalidImage))
        await oldFailure.value
        #expect(priorEditor.failure == nil)
        #expect(store.avatar == png && files.load(for: "52") == png)

        let canceledEditor = LocalAppearanceImageImport()
        canceledEditor.pick(.files, write: store.beginAvatarImport(for: "52"))
        canceledEditor.cancelFiles()
        canceledEditor.acceptFiles(.failure(CocoaError(.userCancelled)))
        #expect(canceledEditor.failure == nil)
        #expect(store.avatar == png)
    }

    @Test func convertsValidImageAndRejectsInvalidOrOversizedInput() throws {
        let png = try AccountAvatarFiles.normalize(Self.samplePNG)
        let image = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        #expect(CGImageSourceGetCount(image) == 1)
        #expect(throws: AccountAvatarFiles.ImportError.invalidImage) {
            try AccountAvatarFiles.normalize(Data([0, 1, 2]))
        }
        #expect(throws: AccountAvatarFiles.ImportError.tooLarge) {
            try AccountAvatarFiles.normalize(Data(repeating: 0, count: 20_000_001))
        }
    }

    #if os(iOS)
    @Test func deviceBackdropRestoreWinsOverAnotherEditorsDelayedImport() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent("BackdropOrder.\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DrawerBackdrop(directory: directory)
        let png = try AccountAvatarFiles.normalize(Self.samplePNG)
        try store.replace(with: png)
        let write = store.beginImport()
        let editor = LocalAppearanceImageImport()
        let slow = DelayedImage()
        let pending = editor.load(write, decode: slow.decode)
        await slow.waitForDecode()
        try store.restoreDefault()
        slow.finish(.success(png))
        await pending.value
        try write.commit(png)
        #expect(store.image == nil && DrawerBackdrop(directory: directory).image == nil)
        #expect(editor.failure == nil)

        let valid = editor.load(store.beginImport()) { png }
        await valid.value
        #expect(store.image != nil && DrawerBackdrop(directory: directory).image != nil)

        let exiting = DelayedImage()
        let closing = editor.load(store.beginImport(), decode: exiting.decode)
        await exiting.waitForDecode()
        editor.retire()
        exiting.finish(.failure(AccountAvatarFiles.ImportError.invalidImage))
        await closing.value
        #expect(editor.failure == nil && store.image != nil)
    }

    @Test func drawerBackdropPersistsSeparatelyAndRejectsBrokenReplacement() throws {
        let root = URL.temporaryDirectory.appendingPathComponent("DrawerBackdropTests.\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DrawerBackdrop(directory: root.appendingPathComponent("backdrops"))
        let avatarFiles = AccountAvatarFiles(directory: root.appendingPathComponent("avatars"))
        let png = try AccountAvatarFiles.normalize(Self.samplePNG)
        try store.replace(with: png)
        try avatarFiles.save(png, for: "fixture")
        #expect(store.image != nil)
        #expect(throws: AccountAvatarFiles.ImportError.invalidImage) {
            try store.replace(with: Data([0, 1, 2]))
        }
        let fresh = DrawerBackdrop(directory: root.appendingPathComponent("backdrops"))
        #expect(fresh.image != nil)
        try fresh.restoreDefault()
        #expect(DrawerBackdrop(directory: root.appendingPathComponent("backdrops")).image == nil)
        #expect(avatarFiles.load(for: "fixture") == png)
    }
    #endif

    private static let samplePNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!
}
