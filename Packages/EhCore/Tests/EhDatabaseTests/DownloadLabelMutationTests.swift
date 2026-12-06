import Foundation
import Testing
@testable import EhDatabase

struct DownloadLabelMutationTests {
    @Test func staleReorderChangesOnlyDisplayOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("labels.sqlite")
        let db = try EhDatabase(storageURL: url)
        try db.insertDownloadLabel("Alpha")
        try db.insertDownloadLabel("Beta")
        #expect(throws: EhDatabase.DownloadLabelMutationError.duplicateName) {
            try db.insertDownloadLabel("Alpha")
        }
        let original = try db.getAllDownloadLabels()
        #expect(original.count == 2)
        let alpha = try #require(original.first { $0.label == "Alpha" })
        let beta = try #require(original.first { $0.label == "Beta" })
        let alphaID = try #require(alpha.id)
        try db.renameDownloadLabel(id: alphaID, from: "Alpha", to: "New Alpha")
        try db.reorderDownloadLabels([beta, alpha])

        let reopened = try EhDatabase(storageURL: url)
        let labels = try reopened.getAllDownloadLabels()
        #expect(labels.map(\.label) == ["Beta", "New Alpha"])
        #expect(labels.map(\.id) == [beta.id, alphaID])
    }
}
