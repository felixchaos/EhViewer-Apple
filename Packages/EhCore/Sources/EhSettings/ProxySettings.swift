import Foundation

/// A snapshot is passed to each new session; editing a copy does not change routing.
///
/// Android's ProxyPreference offers 直接连接, 系统代理, HTTP and SOCKS. The stored mode values
/// predate 直接连接 and SOCKS, so they keep the numbers Apple builds already wrote.
public struct ProxySettings: Equatable, Sendable {
    public static let modeSystem = 0
    public static let modeHTTP = 1
    public static let modeSOCKS = 2
    public static let modeDirect = 3

    public var mode: Int
    public var host: String
    public var port: Int

    public init(mode: Int = 0, host: String = "", port: Int = 0) {
        self.mode = mode
        self.host = host
        self.port = port
    }

    public enum ValidationError: Error {
        case invalidMode, invalidEndpoint
    }

    /// HTTP and SOCKS route through the host and port; the other modes ignore them.
    public var usesEndpoint: Bool { mode == Self.modeHTTP || mode == Self.modeSOCKS }

    public func validated() throws -> Self {
        guard (Self.modeSystem...Self.modeDirect).contains(mode) else { throw ValidationError.invalidMode }
        var normalized = self
        normalized.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if usesEndpoint {
            let separators = CharacterSet.whitespacesAndNewlines
                .union(.controlCharacters).union(CharacterSet(charactersIn: "/?#@"))
            guard !normalized.host.isEmpty,
                  normalized.host.rangeOfCharacter(from: separators) == nil,
                  (1...65535).contains(port)
            else { throw ValidationError.invalidEndpoint }
        }
        return normalized
    }

    /// The URLSession proxy configuration: nil follows the system (VPN, system proxy, PAC),
    /// an empty dictionary connects directly.
    public var connectionProxyDictionary: [AnyHashable: Any]? {
        switch mode {
        case Self.modeDirect:
            return [:]
        case Self.modeHTTP:
            guard let endpoint = try? validated() else { return nil }
            return [
                "HTTPEnable": 1, "HTTPProxy": endpoint.host, "HTTPPort": endpoint.port,
                "HTTPSEnable": 1, "HTTPSProxy": endpoint.host, "HTTPSPort": endpoint.port,
            ]
        case Self.modeSOCKS:
            guard let endpoint = try? validated() else { return nil }
            // kCFNetworkProxiesSOCKS*, which CFNetwork honours on every Apple platform.
            return ["SOCKSEnable": 1, "SOCKSProxy": endpoint.host, "SOCKSPort": endpoint.port]
        default:
            return nil
        }
    }
}
