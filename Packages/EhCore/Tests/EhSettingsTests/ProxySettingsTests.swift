import Foundation
import Testing
@testable import EhSettings

struct ProxySettingsTests {
    @Test func draftAndInvalidApplyDoNotChangeTheSavedEffectiveProxy() throws {
        try withDefaults { defaults in
            defaults.set(1, forKey: "proxy_mode")
            defaults.set("legacy.invalid", forKey: "proxy_host")
            defaults.set(8080, forKey: "proxy_port")
            let settings = AppSettings(defaults: defaults)
            var draft = settings.appliedProxy
            draft.host = "new.invalid"
            #expect(settings.appliedProxy.host == "legacy.invalid")
            draft.port = 0
            #expect(throws: ProxySettings.ValidationError.invalidEndpoint) { try settings.applyProxy(draft) }
            #expect(settings.appliedProxy.host == "legacy.invalid")
            #expect(defaults.dictionary(forKey: "applied_proxy") == nil)

            draft.port = 3128
            try settings.applyProxy(draft)
            let reopened = AppSettings(defaults: defaults)
            #expect(reopened.appliedProxy == draft)
            #expect(reopened.appliedProxy.connectionProxyDictionary?["HTTPSProxy"] as? String == "new.invalid")
            #expect(reopened.appliedProxy.connectionProxyDictionary?["HTTPPort"] as? Int == 3128)
            #expect(defaults.string(forKey: "proxy_host") == "legacy.invalid")

            draft.mode = 0
            try reopened.applyProxy(draft)
            #expect(settings.appliedProxy == draft)
            #expect(settings.appliedProxy.connectionProxyDictionary == nil)
        }
    }

    @Test func validationRejectsIncompleteEndpointsAndNormalizesHost() throws {
        for draft in [
            ProxySettings(mode: 1, host: "", port: 7890),
            ProxySettings(mode: 1, host: "a b", port: 7890),
            ProxySettings(mode: 1, host: "http://a.invalid", port: 7890),
            ProxySettings(mode: 1, host: "a.invalid", port: 65536),
        ] {
            #expect(throws: ProxySettings.ValidationError.invalidEndpoint) { try draft.validated() }
            #expect(draft.connectionProxyDictionary == nil)
        }
        let valid = try ProxySettings(mode: 1, host: "  127.0.0.1 ", port: 65535).validated()
        #expect(valid.host == "127.0.0.1")
        #expect(valid.connectionProxyDictionary?["HTTPSEnable"] as? Int == 1)
        #expect(valid.connectionProxyDictionary?["HTTPProxy"] as? String == "127.0.0.1")
        #expect(valid.connectionProxyDictionary?["HTTPSPort"] as? Int == 65535)
    }

    /// 直接连接 and SOCKS: direct is an empty proxy dictionary (no system proxy), SOCKS
    /// routes through the endpoint and is validated like HTTP; both survive a reopen.
    @Test func directAndSocksModesMapToTheirSessionProxyConfiguration() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            try settings.applyProxy(ProxySettings(mode: ProxySettings.modeDirect, host: "ignored host", port: 0))
            #expect(AppSettings(defaults: defaults).appliedProxy.mode == ProxySettings.modeDirect)
            let direct = try #require(AppSettings(defaults: defaults).appliedProxy.connectionProxyDictionary)
            #expect(direct.isEmpty)

            #expect(throws: ProxySettings.ValidationError.invalidEndpoint) {
                try settings.applyProxy(ProxySettings(mode: ProxySettings.modeSOCKS, host: "", port: 1080))
            }
            try settings.applyProxy(ProxySettings(mode: ProxySettings.modeSOCKS, host: " 127.0.0.1 ", port: 1080))
            let socks = AppSettings(defaults: defaults).appliedProxy
            #expect(socks == ProxySettings(mode: ProxySettings.modeSOCKS, host: "127.0.0.1", port: 1080))
            #expect(socks.connectionProxyDictionary?["SOCKSEnable"] as? Int == 1)
            #expect(socks.connectionProxyDictionary?["SOCKSProxy"] as? String == "127.0.0.1")
            #expect(socks.connectionProxyDictionary?["SOCKSPort"] as? Int == 1080)
            #expect(socks.connectionProxyDictionary?["HTTPProxy"] == nil)

            #expect(throws: ProxySettings.ValidationError.invalidMode) {
                try settings.applyProxy(ProxySettings(mode: 4))
            }
        }
    }

    /// 应用崩溃时保存错误日志: off by default, stored under Android's key, and carried by the
    /// Apple settings backup.
    @Test func saveCrashLogDefaultsOffAndRoundTripsThroughTheBackup() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            #expect(!settings.saveCrashLog)
            settings.saveCrashLog = true
            #expect(defaults.bool(forKey: "save_crash_log"))
            let archive = try SettingsBackup.exportJSON(from: defaults)
            let exported = try #require(try JSONSerialization.jsonObject(with: archive) as? [String: Any])
            #expect(exported["save_crash_log"] as? Bool == true)

            settings.saveCrashLog = false
            let report = try SettingsBackup.restoreJSON(archive, into: defaults)
            #expect(report.skippedUnknownCount == 0)
            #expect(AppSettings(defaults: defaults).saveCrashLog)
            #expect(throws: SettingsBackup.RestoreError.invalidValue(key: "save_crash_log")) {
                try SettingsBackup.restoreJSON(Data(#"{"save_crash_log":1}"#.utf8), into: defaults)
            }
        }
    }

    /// 启动页 订阅 keeps its own stored value next to the older Apple values.
    @Test func launchPageSubscriptionHasItsOwnStoredValue() throws {
        try withDefaults { defaults in
            let settings = AppSettings(defaults: defaults)
            settings.launchPage = AppSettings.launchPageSubscription
            #expect(AppSettings(defaults: defaults).launchPage == 6)
            let report = try SettingsBackup.restoreJSON(Data(#"{"launch_page":6}"#.utf8), into: defaults)
            #expect(report.appliedCount == 1)
        }
    }

    private func withDefaults(_ test: (UserDefaults) throws -> Void) throws {
        let name = "EhProxyFixture-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try test(defaults)
    }
}
