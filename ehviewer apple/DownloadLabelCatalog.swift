import EhDatabase
import EhDownload
import EhSettings
import Foundation
import Observation

/// Shared label definitions and preference mutations. Workspaces own only their filter;
/// DownloadManager still owns the queue and commits label changes to the database.
@MainActor
@Observable
final class DownloadLabelCatalog {
    static let shared = DownloadLabelCatalog()
    static let assignmentsDidChange = Notification.Name("DownloadLabelCatalog.assignmentsDidChange")

    enum DefaultGroup: Equatable {
        case ask
        case ungrouped
        case named(String)

        var label: String? {
            if case .named(let name) = self { return name }
            return nil
        }

        var title: String {
            switch self {
            case .ask: "每次询问"
            case .ungrouped: "默认分组"
            case .named(let name): name
            }
        }
    }

    struct Change {
        let oldName: String
        let newName: String?
    }

    enum MutationError: Error {
        case invalidName
        case busy
    }

    private(set) var records: [DownloadLabelRecord] = []
    private(set) var isMutating = false

    private init() { reload() }

    var defaultGroup: DefaultGroup {
        let settings = AppSettings.shared
        guard settings.hasDefaultDownloadLabel else { return .ask }
        return settings.defaultDownloadLabel.map(DefaultGroup.named) ?? .ungrouped
    }

    var recentFilter: String? {
        get { AppSettings.shared.recentDownloadLabel }
        set { AppSettings.shared.recentDownloadLabel = newValue }
    }

    func setDefault(_ group: DefaultGroup) {
        let settings = AppSettings.shared
        settings.defaultDownloadLabel = group.label
        settings.hasDefaultDownloadLabel = group != .ask
    }

    @discardableResult
    func reload() -> Bool {
        guard let loaded = try? EhDatabase.shared.getAllDownloadLabels() else { return false }
        records = loaded
        if !isMutating, case .named(let name) = defaultGroup, !loaded.contains(where: { $0.label == name }) {
            setDefault(.ungrouped)
        }
        return true
    }

    func create(_ rawName: String) throws {
        guard !isMutating else { throw MutationError.busy }
        let name = try checkedName(rawName)
        try EhDatabase.shared.insertDownloadLabel(name)
        reload()
    }

    func reorder(_ ordered: [DownloadLabelRecord]) throws {
        guard !isMutating else { throw MutationError.busy }
        try EhDatabase.shared.reorderDownloadLabels(ordered)
        reload()
    }

    func rename(_ record: DownloadLabelRecord, to rawName: String) async throws {
        guard !isMutating else { throw MutationError.busy }
        let name = try checkedName(rawName)
        guard let id = record.id, name != record.label else { return }
        isMutating = true
        defer { isMutating = false }
        try await AppDownloadRuntime.manager.renameLabel(id: id, from: record.label, to: name)
        apply(.init(oldName: record.label, newName: name))
    }

    func delete(_ record: DownloadLabelRecord) async throws {
        guard !isMutating else { throw MutationError.busy }
        guard let id = record.id else { return }
        isMutating = true
        defer { isMutating = false }
        try await AppDownloadRuntime.manager.deleteLabel(id: id, expectedName: record.label)
        apply(.init(oldName: record.label, newName: nil))
    }

    func move(_ selection: [Int64: UUID], toGroupID id: Int64?) async -> DownloadManager.GroupMoveOutcome {
        let result = await AppDownloadRuntime.manager.moveDownloads(matching: selection, toGroupID: id)
        if case .moved = result {
            NotificationCenter.default.post(name: Self.assignmentsDidChange, object: nil)
        }
        return result
    }

    private func apply(_ change: Change) {
        if recentFilter == change.oldName { recentFilter = change.newName ?? "" }
        if defaultGroup == .named(change.oldName) {
            setDefault(change.newName.map(DefaultGroup.named) ?? .ungrouped)
        }
        reload()
        NotificationCenter.default.post(name: Self.assignmentsDidChange, object: change)
    }

    private func checkedName(_ rawName: String) throws -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != "默认", name != "全部" else { throw MutationError.invalidName }
        return name
    }
}
