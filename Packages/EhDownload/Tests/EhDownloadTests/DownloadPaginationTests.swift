import Testing
@testable import EhDownload

@Suite struct DownloadPaginationTests {
    @Test func onlyLargeMatchingCollectionsAreSliced() {
        #expect(DownloadPagination(count: 500, requestedPage: 3, pageSize: 50, enabled: true).range == 0..<500)
        #expect(DownloadPagination(count: 501, requestedPage: 3, pageSize: 50, enabled: false).range == 0..<501)
        let middle = DownloadPagination(count: 501, requestedPage: 3, pageSize: 50, enabled: true)
        #expect(middle.isPaginated && middle.pageCount == 11 && middle.range == 150..<200)
        let last = DownloadPagination(count: 501, requestedPage: 99, pageSize: 50, enabled: true)
        #expect(last.index == 10 && last.range == 500..<501)
        #expect(DownloadPagination(count: 0, requestedPage: 99, pageSize: 50, enabled: true).range.isEmpty)
    }

    @Test func fivePageButtonsFollowTheReferenceWindow() {
        for (page, expected) in [(0, 0..<5), (5, 3..<8), (10, 6..<11)] {
            let projection = DownloadPagination(count: 501, requestedPage: page, pageSize: 50, enabled: true)
            #expect(projection.pageButtons == expected)
        }
        #expect(DownloadPagination(count: 501, requestedPage: 1, pageSize: 200, enabled: true).pageButtons == 0..<3)
    }

    @Test(arguments: [50, 100, 200, 300, 500])
    func pagesPartitionListWithoutRepeatingOrSkippingRecords(_ size: Int) {
        let count = 1_123
        let root = DownloadPagination(count: count, requestedPage: 0, pageSize: size, enabled: true)
        let offsets = (0..<root.pageCount).flatMap {
            DownloadPagination(count: count, requestedPage: $0, pageSize: size, enabled: true).range
        }
        #expect(offsets == Array(0..<count))
    }
}
