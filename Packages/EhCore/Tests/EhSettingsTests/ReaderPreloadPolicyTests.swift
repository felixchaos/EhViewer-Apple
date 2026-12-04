import Foundation
import Testing
@testable import EhSettings

@Suite struct ReaderPreloadPolicyTests {
    @Test func olderDeviceOffersDistinctBudgetsWithoutLosingSavedChoice() throws {
        let suite = "EhReaderPreloadTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)

        #expect(settings.preloadImage == 5)
        #expect(ReaderPreloadPolicy.choices(requested: 5, deviceLimit: 4) == [3, 4, 5])
        #expect(ReaderPreloadPolicy.effectiveCount(requested: 5, deviceLimit: 4) == 4)
        #expect(ReaderPreloadPolicy.choices(requested: 3, deviceLimit: 4) == [3, 4])
        #expect(ReaderPreloadPolicy.choices(requested: 8, deviceLimit: 7) == [3, 5, 7, 8])
        #expect(ReaderPreloadPolicy.choices(requested: 2, deviceLimit: 6) == [2, 3, 5, 6])
        #expect(ReaderPreloadPolicy.choices(requested: 5, deviceLimit: 17) == [3, 5, 7, 11, 13, 17])
        #expect(settings.preloadImage == 5)

        settings.preloadImage = 3
        #expect(AppSettings(defaults: defaults).preloadImage == 3)
    }

    @Test func availableChoicesChangeTheActualDirectionalReaderWindow() {
        let low = ReaderPreloadPolicy.effectiveCount(requested: 3, deviceLimit: 4)
        let capped = ReaderPreloadPolicy.effectiveCount(requested: 5, deviceLimit: 4)
        #expect(ReaderPreloadPolicy.window(page: 6, totalPages: 12, forward: true, count: low) == 5...9)
        #expect(ReaderPreloadPolicy.window(page: 6, totalPages: 12, forward: true, count: capped) == 5...10)
        #expect(ReaderPreloadPolicy.window(page: 6, totalPages: 12, forward: false, count: capped) == 2...7)
        #expect(ReaderPreloadPolicy.window(page: 0, totalPages: 12, forward: false, count: capped) == 0...1)
        #expect(ReaderPreloadPolicy.window(page: 11, totalPages: 12, forward: true, count: capped) == 10...11)
        #expect(ReaderPreloadPolicy.window(page: 0, totalPages: 0, forward: true, count: capped) == nil)
    }
}
