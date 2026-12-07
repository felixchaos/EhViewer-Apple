import EhModels
import Foundation
import Observation

/// A mounted detail owns only its direct children. The surrounding workspace
/// still owns tag navigation, and the platform stack owns interactive Back.
@MainActor @Observable
final class GalleryDetailNavigation {
    enum Destination: Hashable {
        case metadata
        case coverSearch(GalleryCoverSearchRoute)
        case related(GalleryBrowseSearch, title: String)
        case version(WorkspaceGalleryDestination)
        case previews
        case comments
    }

    struct VersionPicker: Identifiable {
        let id = UUID()
        let versions: [NewVersion]
    }

    private enum State {
        case idle
        case child(Destination)
        case choosing(VersionPicker)
        case dismissing(WorkspaceGalleryDestination?)
    }

    private var state: State = .idle

    var isIdle: Bool {
        if case .idle = state { return true }
        return false
    }

    var child: Destination? {
        if case .child(let destination) = state { return destination }
        return nil
    }

    var versionPicker: VersionPicker? {
        if case .choosing(let picker) = state { return picker }
        return nil
    }

    func push(_ destination: Destination) {
        guard isIdle else { return }
        state = .child(destination)
    }

    func childPopped() {
        guard case .child = state else { return }
        state = .idle
    }

    func showVersions(_ versions: [NewVersion]) {
        guard isIdle, !versions.isEmpty else { return }
        state = .choosing(VersionPicker(versions: versions))
    }

    func dismissPicker(id: UUID? = nil) {
        guard case .choosing(let picker) = state, id == nil || picker.id == id else { return }
        state = .dismissing(nil)
    }

    func chooseVersion(id: UUID, destination: WorkspaceGalleryDestination) {
        guard case .choosing(let picker) = state, picker.id == id,
              picker.versions.contains(where: {
                  $0.gid == destination.gallery.gid && $0.token == destination.gallery.token
              }) else { return }
        state = .dismissing(destination)
    }

    /// Do not push underneath a still-dismissing system presentation.
    func pickerDidDismiss(workspaceIsActive: Bool) {
        switch state {
        case .dismissing(let destination):
            if workspaceIsActive, let destination {
                state = .child(.version(destination))
            } else {
                state = .idle
            }
        case .choosing:
            state = .idle
        case .idle, .child:
            break
        }
    }
}
