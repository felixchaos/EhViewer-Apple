import Testing
@testable import EhCookie

struct StartupCredentialMigrationTests {
    private final class Disk {
        var legacy: EhCredentials?
        var committed: EhCredentials?
        var saveSucceeds: Bool
        var events: [String] = []

        init(legacy: EhCredentials?, committed: EhCredentials?, saveSucceeds: Bool) {
            self.legacy = legacy
            self.committed = committed
            self.saveSucceeds = saveSucceeds
        }
    }

    /// Each process reads fresh from the two durable stores. Its session
    /// copy goes away when this process ends.
    private func launch(with disk: Disk, probeSucceeded: Bool = true) -> EhCredentials? {
        var session: EhCredentials?
        EhCookieManager.restoreAtStartup(
            canUseStore: probeSucceeded,
            readCookies: { disk.legacy ?? EhCredentials() },
            save: { value in
                disk.events.append("save")
                guard disk.saveSucceeds else { return false }
                disk.committed = value
                return true
            },
            load: {
                disk.events.append("load")
                return disk.committed
            },
            retireDurableCookies: {
                disk.events.append("retire")
                disk.legacy = nil
            },
            installSession: { value in
                disk.events.append("install")
                session = value
            }
        )
        return session ?? disk.legacy
    }

    @Test func failedWriteRetainsLegacyIdentityOverStaleStoreUntilRetryCommits() {
        let previous = EhCredentials(memberId: "fixture-A", passHash: "mock-A")
        let legacy = EhCredentials(memberId: "fixture-B", passHash: "mock-B", igneous: "mock-access")
        let disk = Disk(legacy: legacy, committed: previous, saveSucceeds: false)

        #expect(launch(with: disk) == legacy)
        #expect(disk.legacy == legacy)
        #expect(disk.committed == previous)
        #expect(disk.events == ["save"])
        // Relaunch while the write is still failing: no in-memory copy survives.
        #expect(launch(with: disk) == legacy)
        #expect(disk.events == ["save", "save"])

        disk.saveSucceeds = true
        disk.events.removeAll()
        #expect(launch(with: disk) == legacy)
        #expect(disk.legacy == nil)
        #expect(disk.committed == legacy)
        #expect(disk.events == ["save", "retire", "install"])

        disk.events.removeAll()
        #expect(launch(with: disk) == legacy)
        #expect(disk.events == ["load", "install"])
    }

    @Test func unavailableStoreLeavesTheDurablePairUntouched() {
        let legacy = EhCredentials(memberId: "fixture-C", passHash: "mock-C")
        let disk = Disk(legacy: legacy, committed: nil, saveSucceeds: false)
        #expect(launch(with: disk, probeSucceeded: false) == legacy)
        #expect(disk.legacy == legacy)
        #expect(disk.events.isEmpty)
    }

    @Test func partialLegacyIdentityDoesNotReplaceACompleteStoreRecord() {
        let saved = EhCredentials(memberId: "fixture-D", passHash: "mock-D")
        let disk = Disk(legacy: EhCredentials(memberId: "fixture-X", passHash: ""),
                        committed: saved, saveSucceeds: true)
        #expect(launch(with: disk) == saved)
        #expect(disk.committed == saved)
        #expect(disk.events == ["load", "install"])
    }
}
