import Foundation
import EhModels
import SwiftSoup

public enum HomeParser {
    private static let number = #"([0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)"#
    private static let quota = try! NSRegularExpression(
        pattern: "^You are currently at " + number + " towards (?:your account limit|a limit) of " + number + #"\.$"#
    )
    private static let reset = try! NSRegularExpression(
        pattern: "^(?:You can reset your image quota by spending |Reset Cost: )" + number + #" GP\.?$"#
    )

    private static let gpNumber = try! NSRegularExpression(pattern: "^" + number + "$")

    /// No numeric snapshot is distinct from zero used. No assumptions about
    /// IP-based limits are made when the server provides no recognizable data.
    public static func parse(_ body: String) -> HomeDetail? {
        guard let document = try? SwiftSoup.parse(body),
              let paragraphs = try? document.select("p") else { return nil }
        var counts: [[Int]] = []
        var costs: [Int] = []
        for paragraph in paragraphs {
            guard let text = try? paragraph.text() else { continue }
            if let values = captures(quota, in: text, groups: 2) { counts.append(values) }
            if let cost = captures(reset, in: text, groups: 1)?.first { costs.append(cost) }
        }
        guard counts.count == 1, costs.count == 1, counts[0][1] > 0 else { return nil }
        return HomeDetail(currentUsed: counts[0][0], totalLimit: counts[0][1], resetCost: costs[0],
                          gpBreakdown: gpBreakdown(in: document))
    }

    private static func gpBreakdown(in document: Document) -> HomeDetail.GPBreakdown? {
        guard let headings = try? document.select("h2") else { return nil }
        let matches = headings.filter { (try? $0.text().lowercased()) == "total gp gained" }
        guard matches.count == 1, let heading = matches.first,
              let box = try? heading.nextElementSibling(),
              box.hasClass("homebox"), let rows = try? box.select("table tr") else { return nil }

        let sources: Set<String> = ["gp from gallery visits", "gp from torrent completions",
                                    "gp from archive downloads", "gp from hentai@home"]
        var amounts: [String: Int] = [:]
        for row in rows {
            let cells = Array(row.children()).filter { $0.tagName() == "td" }
            guard cells.count == 2, let source = try? cells[1].text().lowercased(),
                  sources.contains(source) else { continue }
            guard amounts[source] == nil, let text = try? cells[0].text(),
                  let value = captures(gpNumber, in: text, groups: 1)?.first else { return nil }
            amounts[source] = value
        }

        guard let galleryVisits = amounts["gp from gallery visits"],
              let torrentCompletions = amounts["gp from torrent completions"],
              let archiveDownloads = amounts["gp from archive downloads"],
              let hentaiAtHome = amounts["gp from hentai@home"] else { return nil }
        return .init(galleryVisits: galleryVisits, torrentCompletions: torrentCompletions,
                     archiveDownloads: archiveDownloads, hentaiAtHome: hentaiAtHome)
    }

    private static func captures(_ regex: NSRegularExpression, in text: String, groups: Int) -> [Int]? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        var values: [Int] = []
        for group in 1...groups {
            guard let range = Range(match.range(at: group), in: text),
                  let value = Int(text[range].replacingOccurrences(of: ",", with: "")) else { return nil }
            values.append(value)
        }
        return values
    }
}
