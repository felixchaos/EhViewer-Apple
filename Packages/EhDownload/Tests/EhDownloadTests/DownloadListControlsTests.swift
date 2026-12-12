import EhModels
import Testing
@testable import EhDownload

/// Android DownloadSearchController: status, kind, sort and search each transform the label's
/// whole list, so the latest replaces the others; the search key outlives a filter.
@Suite struct DownloadListControlsTests {
    @Test func eachChoiceReplacesThePreviousFilterSortOrSearch() {
        var controls = DownloadListControls()
        controls.setOrder(DownloadListOrder(.title, ascending: true))
        controls.setCategory(.known(.manga))
        #expect(controls.category == .known(.manga))
        #expect(controls.order == DownloadListOrder())
        controls.setStatus(.finished)
        #expect(controls.status == .finished)
        #expect(controls.category == .all)

        controls.applySearch("crown")
        #expect(controls.isSearchApplied)
        #expect(controls.status == .all)
        controls.setStatus(.failed)
        #expect(!controls.isSearchApplied, "A filter works on the label's list, not the search result.")
        #expect(controls.searchKey == "crown", "mSearchKey is kept for the dialog and the next label.")
    }

    @Test func labelChangeDropsTheFilterAndSearchesAgainWithTheKey() {
        var controls = DownloadListControls()
        controls.applySearch("crown")
        controls.setOrder(DownloadListOrder(.rating, ascending: false))
        controls.labelChanged()
        #expect(controls.order == DownloadListOrder())
        #expect(controls.isSearchApplied)

        controls.applySearch("")
        controls.setCategory(.localImport)
        controls.labelChanged()
        #expect(controls == DownloadListControls())
    }

    @Test func reloadAfterAnImportShowsTheWholeLabelAndKeepsTheKey() {
        var controls = DownloadListControls(status: .waiting)
        controls.applySearch("crown")
        controls.reload()
        #expect(!controls.isSearchApplied)
        #expect(controls.status == .all)
        #expect(controls.searchKey == "crown")
    }
}
