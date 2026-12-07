import Foundation
import Observation

enum DownloadNotificationDestination: Equatable {
    case list
    case task(Int64)

    init?(category: String, userInfo: [AnyHashable: Any]) {
        switch category {
        case "DOWNLOADING":
            guard let gid = userInfo["gid"] as? Int64, gid > 0 else { return nil }
            self = .task(gid)
        case "DOWNLOADED":
            guard userInfo["action"] as? String == "open_downloads" else { return nil }
            self = .list
        default:
            return nil
        }
    }
}

/// A platform snapshot, not an ownership claim by the first mounted view.
struct DownloadNotificationWindowContext {
    var sceneID: String?
    var isActive: Bool
    var acceptsUntargeted: Bool
}

/// Before any window exists, retain the latest response per recipient.
/// Only its matching active scene, or the native untargeted fallback, may take it.
@MainActor @Observable
final class DownloadNotificationInbox {
    struct Request: Equatable {
        let sequence: UUID
        let destination: DownloadNotificationDestination
        let targetSceneID: String?
    }

    static let shared = DownloadNotificationInbox()
    private(set) var pending: [Request] = []

    func receive(category: String, userInfo: [AnyHashable: Any], targetSceneID: String? = nil) {
        guard let destination = DownloadNotificationDestination(category: category, userInfo: userInfo) else { return }
        pending.removeAll { $0.targetSceneID == targetSceneID }
        pending.append(.init(sequence: UUID(), destination: destination, targetSceneID: targetSceneID))
    }

    func take(for window: DownloadNotificationWindowContext, isReady: Bool) -> DownloadNotificationDestination? {
        guard window.isActive, isReady else { return nil }
        func isForWindow(_ request: Request) -> Bool {
            if let target = request.targetSceneID { return window.sceneID == target }
            return window.acceptsUntargeted
        }
        // If both a stale cold-open and a later explicit response belong here,
        // open just the latest. Keep all requests intended for other windows.
        guard let request = pending.last(where: isForWindow) else { return nil }
        pending.removeAll(where: isForWindow)
        return request.destination
    }

    func discard(sceneIDs: Set<String>) {
        pending.removeAll { request in
            request.targetSceneID.map(sceneIDs.contains) ?? false
        }
    }
}
