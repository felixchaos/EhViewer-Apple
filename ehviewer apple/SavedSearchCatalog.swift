import EhDatabase
import Foundation
import Observation

/// One persistent projection across all drawers. Presentation owns only edit
/// mode and the records shown when a gesture or confirmation was created.
@MainActor
@Observable
final class SavedSearchCatalog {
    static let shared = SavedSearchCatalog(database: .shared)

    enum State {
        case notLoaded
        case loaded([QuickSearchRecord])
        case failed
    }

    private(set) var state = State.notLoaded
    @ObservationIgnored private let read: () throws -> [QuickSearchRecord]
    @ObservationIgnored private let commit: (EhDatabase.QuickSearchMutation) throws -> [QuickSearchRecord]

    convenience init(database: EhDatabase) {
        self.init(read: {
            guard !database.isDegraded else { throw EhDatabase.QuickSearchStorageError.unavailable }
            return try database.getAllQuickSearches()
        }, commit: database.mutateQuickSearches)
    }

    init(read: @escaping () throws -> [QuickSearchRecord],
         commit: @escaping (EhDatabase.QuickSearchMutation) throws -> [QuickSearchRecord]) {
        self.read = read
        self.commit = commit
    }

    var records: [QuickSearchRecord] {
        guard case let .loaded(rows) = state else { return [] }
        return rows
    }

    func record(id: Int64) -> QuickSearchRecord? {
        records.first { $0.id == id }
    }

    func loadIfNeeded() {
        if case .loaded = state { return }
        reload()
    }

    func reload() {
        do { state = .loaded(try read()) }
        catch {
            if case .loaded = state { return }
            state = .failed
        }
    }

    func save(_ record: QuickSearchRecord) throws {
        state = .loaded(try commit(.insert(record)))
    }

    func delete(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        state = .loaded(try commit(.delete(ids)))
    }

    func move(in shownIDs: [Int64], from offsets: IndexSet, to destination: Int) throws {
        let currentIDs = records.compactMap(\.id)
        guard records.count == currentIDs.count, shownIDs == currentIDs,
              offsets.allSatisfy(shownIDs.indices.contains),
              (0...shownIDs.count).contains(destination) else {
            throw EhDatabase.QuickSearchOrderError.staleOrder
        }
        let moving = offsets.map { shownIDs[$0] }
        let insertion = destination - offsets.filter { $0 < destination }.count
        var reordered = shownIDs.enumerated().compactMap { offsets.contains($0.offset) ? nil : $0.element }
        reordered.insert(contentsOf: moving, at: insertion)
        do {
            state = .loaded(try commit(.reorder(expected: shownIDs, desired: reordered)))
        } catch EhDatabase.QuickSearchOrderError.staleOrder {
            // A DB writer outside the current presentation won. Display the
            // current committed order, but never reinterpret the old gesture.
            reload()
            throw EhDatabase.QuickSearchOrderError.staleOrder
        }
    }
}
