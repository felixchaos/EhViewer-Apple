import Foundation

/// Reads the three login cookies from a browser export, request header, or pasted key/value pairs.
public enum EhCookieTextParser {
    public struct Result: Equatable {
        public var memberId: String?
        public var passHash: String?
        public var igneous: String?

        public init(memberId: String? = nil, passHash: String? = nil, igneous: String? = nil) {
            self.memberId = memberId
            self.passHash = passHash
            self.igneous = igneous
        }

        /// igneous is only needed for ExHentai.
        public var isUsable: Bool { memberId?.isEmpty == false && passHash?.isEmpty == false }

        fileprivate mutating func record(_ key: String, value rawValue: String) {
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return }
            switch key.lowercased() {
            case "ipb_member_id": if memberId == nil { memberId = value }
            case "ipb_pass_hash": if passHash == nil { passHash = value }
            case "igneous": if igneous == nil, value.lowercased() != "mystery" { igneous = value }
            default: break
            }
        }
    }

    private static let keys = ["ipb_member_id", "ipb_pass_hash", "igneous"]

    private static let inlinePattern = try! NSRegularExpression(
        pattern: #"(?<![\w-])(ipb_member_id|ipb_pass_hash|igneous)["']?\s*[:=]\s*["']?([^;,\s"'}\]]+)"#,
        options: [.caseInsensitive]
    )

    public static func parse(_ raw: String) -> Result {
        var result = Result()
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return result }

        // Metadata may appear anywhere between name and value in browser exports.
        // Parse their structure instead of scanning unrelated fields for cookie-like text.
        if text.first == "[" || text.first == "{" {
            guard let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return result }
            let entries: [Any]
            if let array = json as? [Any] {
                entries = array
            } else if let object = json as? [String: Any], object["name"] == nil {
                // Also retain compact key/value JSON pasted into older builds.
                // Do not interpret cookie metadata or nested objects as keys.
                for key in keys {
                    if let value = object[key] as? String { result.record(key, value: value) }
                }
                return result
            } else {
                entries = [json]
            }
            for entry in entries {
                guard let cookie = entry as? [String: Any],
                      let name = cookie["name"] as? String,
                      let value = cookie["value"] as? String else { continue }
                result.record(name, value: value)
            }
            return result
        }

        let range = NSRange(text.startIndex..., in: text)
        for match in inlinePattern.matches(in: text, range: range) {
            guard let keyRange = Range(match.range(at: 1), in: text),
                  let valueRange = Range(match.range(at: 2), in: text) else { continue }
            result.record(String(text[keyRange]), value: String(text[valueRange]))
        }
        return result
    }

    public static func mentionsAnyKey(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        return keys.contains { lower.contains($0) }
    }
}
