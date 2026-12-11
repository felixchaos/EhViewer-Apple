import Foundation
import Observation
import EhAPI
import EhCookie
import EhModels

@MainActor
@Observable
final class SubscriptionTagStore {
    struct Identity: Hashable {
        let site: EhSite
        let member: String?
        let revision: EhCookieManager.SessionRevision
    }

    struct Scope: Hashable {
        fileprivate let identity: Identity
        fileprivate let epoch: UUID
    }

    struct Snapshot {
        var rows: [UserTag]?
        var loadError: String?
        var operationError: String?
        var isMutating = false
        var busyTagID: String?
    }

    enum Outcome: Equatable { case confirmed, failed, retired, busy }
    typealias Request = EhAPI.SubscriptionTagRequest
    typealias Transport = @MainActor (Identity, Request) async throws -> [UserTag]

    static let shared = makeShared()

    @ObservationIgnored private let identity: @MainActor () -> Identity
    @ObservationIgnored private let transport: Transport
    private var epoch = UUID()
    private var publishedScope: Scope?
    private var published = Snapshot()
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var readID: UUID?
    @ObservationIgnored private var writer: Task<Outcome, Never>?

    init(identity: @escaping @MainActor () -> Identity, transport: @escaping Transport) {
        self.identity = identity
        self.transport = transport
    }

    var scope: Scope { Scope(identity: identity(), epoch: epoch) }
    var snapshot: Snapshot { publishedScope == scope ? published : Snapshot() }

    func retire() {
        reader?.cancel()
        writer?.cancel()
        readID = nil
        reader = nil
        writer = nil
        epoch = UUID()
        publishedScope = nil
        published = Snapshot()
    }

    private func prepare(_ expected: Scope) -> Bool {
        guard expected == scope else { return false }
        // Capture the old scope separately: both views read the same snapshot,
        // and an inactive scope's rows are never exposed during a transition.
        if let publishedScope, publishedScope != expected {
            reader?.cancel()
            writer?.cancel()
            reader = nil
            readID = nil
            writer = nil
            published = Snapshot()
        }
        publishedScope = expected
        return true
    }

    func refresh(in expected: Scope, force: Bool = false) async {
        guard prepare(expected), writer == nil else { return }
        if let reader { await reader.value; return }
        guard force || published.rows == nil else { return }
        let receipt = UUID()
        readID = receipt
        published.loadError = nil
        let work = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await read(in: expected, receipt: receipt)
        }
        // Use the same receiver even if a presenting view closes mid-read.
        reader = work
        await work.value
    }

    private func read(in expected: Scope, receipt: UUID) async {
        defer {
            if scope == expected, readID == receipt {
                readID = nil
                reader = nil
            }
        }
        guard scope == expected, readID == receipt, !Task.isCancelled else { return }
        do {
            let rows = try await transport(expected.identity, .load)
            guard scope == expected, readID == receipt, !Task.isCancelled else { return }
            try Self.validate(rows)
            published.rows = rows
            published.operationError = nil
        } catch {
            guard scope == expected, readID == receipt, !Task.isCancelled,
                  !(error is CancellationError) else { return }
            published.loadError = Self.message(error)
        }
    }

    @discardableResult
    /// `hidden` adds the tags as hidden instead of watched (Android's tag dialog 排除).
    func add(_ keywords: [String], in expected: Scope, hidden: Bool = false) async -> Outcome {
        var seen: Set<String> = []
        let rows = keywords.map(Self.canonicalName).filter {
            !$0.isEmpty && seen.insert($0.lowercased()).inserted
        }
        return await apply(rows.map { .add(UserTag(tagName: $0, watched: !hidden, hidden: hidden)) }, in: expected)
    }

    @discardableResult
    func remove(_ rows: [UserTag], in expected: Scope) async -> Outcome {
        var seen: Set<String> = []
        return await apply(rows.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }.map(Request.remove),
                           in: expected)
    }

    private func apply(_ commands: [Request], in expected: Scope) async -> Outcome {
        guard prepare(expected) else { return .retired }
        guard writer == nil else { return .busy }
        guard !commands.isEmpty else { return .failed }
        reader?.cancel()
        reader = nil
        readID = nil
        published.loadError = nil
        published.operationError = nil
        published.isMutating = true
        let task = Task { [weak self] in
            guard let self else { return Outcome.retired }
            return await run(commands, in: expected)
        }
        writer = task
        return await task.value
    }

    private func run(_ commands: [Request], in expected: Scope) async -> Outcome {
        defer {
            if scope == expected {
                writer = nil
                published.isMutating = false
                published.busyTagID = nil
            }
        }
        do {
            for command in commands {
                guard scope == expected, !Task.isCancelled else { return .retired }
                if case let .remove(tag) = command { published.busyTagID = tag.id }
                else { published.busyTagID = nil }
                let rows = try await transport(expected.identity, command)
                guard scope == expected, !Task.isCancelled else { return .retired }
                try Self.validate(rows)
                switch command {
                case .load: break
                case let .add(tag):
                    guard rows.contains(where: { $0.tagName.caseInsensitiveCompare(tag.tagName) == .orderedSame }) else {
                        throw UnconfirmedChange()
                    }
                case let .remove(tag):
                    guard !rows.contains(where: { $0.id == tag.id }) else { throw UnconfirmedChange() }
                }
                // Keep each confirmed operation if a later one in the batch fails.
                published.rows = rows
            }
            return .confirmed
        } catch {
            guard scope == expected, !Task.isCancelled, !(error is CancellationError) else { return .retired }
            published.operationError = Self.message(error)
            return .failed
        }
    }

    private struct UnconfirmedChange: LocalizedError {
        var errorDescription: String? { "未确认标签变更。可刷新列表查看结果。" }
    }

    private static func validate(_ rows: [UserTag]) throws {
        let ids = rows.map(\.id)
        guard rows.allSatisfy({ !$0.id.isEmpty && !$0.tagName.isEmpty }),
              Set(ids).count == ids.count else { throw UnconfirmedChange() }
    }

    private static func message(_ error: Error) -> String {
        EhError.localizedMessage(for: error)
    }

    static func canonicalName(_ keyword: String) -> String {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let delimiters = CharacterSet(charactersIn: "\"$")
        guard let colon = trimmed.firstIndex(of: ":") else {
            return trimmed.trimmingCharacters(in: delimiters)
        }
        return String(trimmed[...colon]) + trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: delimiters)
    }

    private static func makeShared() -> SubscriptionTagStore {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            let fixture = OfflineSubscriptionTags()
            return SubscriptionTagStore(identity: {
                Identity(site: GallerySiteSession.requestedSite, member: EhOfflineUIFixture.drawerMember,
                         revision: EhCookieManager.shared.sessionRevision)
            }, transport: { scope, command in try fixture.send(command, to: scope) })
        }
        #endif
        return SubscriptionTagStore(identity: {
            Identity(site: GallerySiteSession.requestedSite, member: AccountProfileStore.shared.memberID,
                     revision: EhCookieManager.shared.sessionRevision)
        }, transport: { scope, command in
            try await EhAPI.shared.subscriptionTags(command, site: scope.site, revision: scope.revision)
        })
    }
}

#if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
@MainActor
private final class OfflineSubscriptionTags {
    private var byAccount: [SubscriptionTagStore.Identity: [UserTag]] = [:]
    private var next = 0
    private let extended = ProcessInfo.processInfo.environment["EH_FIXTURE_SUBSCRIPTION_TAGS"] == "1"

    func send(_ command: SubscriptionTagStore.Request, to scope: SubscriptionTagStore.Identity) throws -> [UserTag] {
        var rows = byAccount[scope] ?? seed(scope)
        switch command {
        case .load: break
        case let .add(tag):
            var tagged = tag
            next += 1
            tagged.userTagId = "created-\(next)"
            rows.append(tagged)
        case let .remove(tag):
            if tag.id == "fixture-denied" {
                throw NSError(domain: "NeutralTags", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "测试标签无法移除"])
            }
            rows.removeAll { $0.id == tag.id }
            rows.reverse()
        }
        byAccount[scope] = rows
        return rows
    }

    private func seed(_ scope: SubscriptionTagStore.Identity) -> [UserTag] {
        if !extended { return [.init(userTagId: "offline", tagName: "artist:drawer fixture", watched: true)] }
        if scope.member == "970022" {
            return [.init(userTagId: "fixture-new", tagName: "artist:other neutral account", watched: true)]
        }
        return [
            .init(userTagId: "offline", tagName: "artist:drawer fixture", watched: true),
            .init(userTagId: "fixture-denied", tagName: "artist:neutral retained", watched: false, hidden: true, tagWeight: -2),
        ]
    }
}
#endif
