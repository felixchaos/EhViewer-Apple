import Foundation
import EhCookie

/// Bind cloud effects to the committed credentials and the site generation.
/// Site cycles and same-member reimports retire the old context independently.
struct CloudFavoriteContext: Equatable {
    let generation: UUID
    let siteID: Int
    let accountRevision: EhCookieManager.SessionRevision?

    init(generation: UUID, siteID: Int, accountRevision: EhCookieManager.SessionRevision? = nil) {
        self.generation = generation
        self.siteID = siteID
        self.accountRevision = accountRevision
    }

    enum Superseded: Error { case contextChanged }

    func perform(
        current: () -> Self,
        request: () async throws -> Void,
        commit: () throws -> Void
    ) async throws {
        guard self == current() else { throw Superseded.contextChanged }
        do {
            try await request()
        } catch {
            guard self == current() else { throw Superseded.contextChanged }
            throw error
        }
        // Guard local effects; a request already dispatched may still succeed remotely.
        guard self == current() else { throw Superseded.contextChanged }
        try commit()
    }
}
