import EhModels
import Foundation
import Testing
@testable import ehviewer_apple

@MainActor
struct GalleryDetailNavigationTests {
    private let version = NewVersion(gid: 20, token: "fixture", name: "Next Edition")

    @Test func eachDetailOwnsOneChildAndReturnsOneLevelAtATime() {
        let parent = GalleryDetailNavigation()
        let child = GalleryDetailNavigation()
        parent.push(.metadata)
        parent.push(.comments)
        parent.showVersions([version])
        #expect(parent.child == .metadata)
        #expect(parent.versionPicker == nil)
        child.push(.previews)
        child.childPopped()
        #expect(parent.child == .metadata)
        parent.childPopped()
        parent.push(.comments)
        #expect(parent.child == .comments)
    }

    @Test func pickerCommitsOnlyAfterDismissalAndKeepsTheOrigin() throws {
        let nav = GalleryDetailNavigation()
        let origin = TagWorkspaceOrigin(scope: .localFavorites, query: "fixture")
        let target = WorkspaceGalleryDestination(
            gallery: GalleryInfo(gid: version.gid, token: version.token, title: version.name), origin: origin)
        nav.showVersions([version])
        let picker = try #require(nav.versionPicker)
        nav.chooseVersion(id: picker.id, destination: target)
        #expect(nav.versionPicker == nil)
        #expect(nav.child == nil)
        nav.dismissPicker(id: picker.id)
        nav.push(.metadata)
        nav.pickerDidDismiss(workspaceIsActive: true)
        #expect(nav.child == .version(target))
        nav.pickerDidDismiss(workspaceIsActive: true)
        #expect(nav.child == .version(target))
    }

    @Test func cancelledPickerCallbacksCannotChooseForAReopenedPicker() throws {
        let nav = GalleryDetailNavigation()
        let target = WorkspaceGalleryDestination(
            gallery: GalleryInfo(gid: version.gid, token: version.token, title: version.name), origin: .browse)
        nav.showVersions([version])
        let original = try #require(nav.versionPicker)
        nav.dismissPicker(id: original.id)
        nav.showVersions([version])
        #expect(nav.versionPicker == nil)
        nav.pickerDidDismiss(workspaceIsActive: true)
        nav.showVersions([version])
        let reopened = try #require(nav.versionPicker)
        nav.chooseVersion(id: original.id, destination: target)
        nav.dismissPicker(id: original.id)
        #expect(nav.versionPicker?.id == reopened.id)
        nav.chooseVersion(id: reopened.id, destination: target)
        nav.pickerDidDismiss(workspaceIsActive: false)
        #expect(nav.isIdle)
    }
}
