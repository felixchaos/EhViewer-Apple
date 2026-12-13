import Foundation
import EhModels

/// What the scenes of one layer ask of the shell: open a scene page, go back, open the drawer,
/// open a tag's gallery list, start a download, read a gallery directly.
///
/// One object per layer, alive as long as the layer. The environment values that carry it
/// (`ehSceneChrome`, `ehSceneNavigation`, `ehTagWorkspaceNavigation`, `ehDownloadStart`) compare
/// it by identity, so they are equal on every pass of the shell's body and no scene runs its
/// body again because the shell did. Each action calls the shell's current handlers, which read
/// the shell's state when called and check that the layer is still the one on top.
@MainActor
final class WorkspaceSceneActions {
    let workspaceID: UUID
    private weak var host: WorkspaceSceneHost?

    fileprivate init(workspaceID: UUID, host: WorkspaceSceneHost) {
        self.workspaceID = workspaceID
        self.host = host
    }

    func goBack() { host?.handlers.goBack() }

    func openTag(_ route: TagWorkspaceRoute) { host?.handlers.openTag(workspaceID, route) }

    func startDownload(_ request: DownloadStartRequest) { host?.handlers.startDownload(workspaceID, request) }

    #if os(iOS)
    func openDrawer() { host?.handlers.openDrawer(workspaceID) }

    func open(_ page: EhScenePage) { host?.handlers.open(workspaceID, page) }

    func closeGroup(_ group: String) { host?.handlers.closeGroup(group) }

    func requestDirectRead(_ gallery: GalleryInfo) { host?.handlers.requestDirectRead(workspaceID, gallery) }
    #endif
}

/// The shell's side of `WorkspaceSceneActions`: one actions object per layer, and the handlers
/// they call. The shell replaces the handlers on each pass of its body; nothing observes them,
/// so replacing them re-evaluates no view.
@MainActor
final class WorkspaceSceneHost {
    struct Handlers {
        var goBack: () -> Void = {}
        var openTag: (UUID, TagWorkspaceRoute) -> Void = { _, _ in }
        var startDownload: (UUID, DownloadStartRequest) -> Void = { _, _ in }
        #if os(iOS)
        var openDrawer: (UUID) -> Void = { _ in }
        var open: (UUID, EhScenePage) -> Void = { _, _ in }
        var closeGroup: (String) -> Void = { _ in }
        var requestDirectRead: (UUID, GalleryInfo) -> Void = { _, _ in }
        #endif
    }

    fileprivate private(set) var handlers = Handlers()
    private var actionsByLayer: [UUID: WorkspaceSceneActions] = [:]

    /// Takes the shell's handlers from its latest body pass and forgets the layers that left the
    /// stack (a layer still sliding out keeps the object its environment already holds).
    func update(_ handlers: Handlers, layers: some Sequence<UUID>) {
        self.handlers = handlers
        let kept = Set(layers)
        guard actionsByLayer.keys.contains(where: { !kept.contains($0) }) else { return }
        actionsByLayer = actionsByLayer.filter { kept.contains($0.key) }
    }

    /// The layer's actions object, the same one for as long as the layer is on the stack.
    func actions(for workspaceID: UUID) -> WorkspaceSceneActions {
        if let actions = actionsByLayer[workspaceID] { return actions }
        let actions = WorkspaceSceneActions(workspaceID: workspaceID, host: self)
        actionsByLayer[workspaceID] = actions
        return actions
    }
}
