import Foundation

/// Governance is presentation metadata. It never changes agent configuration or skill files.
struct SkillGovernanceCatalog {
    struct Entry: Decodable {
        let name: String
        let category: String?
        let summary: String?
        let publicListed: Bool?
        let applicationOnly: Bool?
    }
    struct Named: Decodable { let name: String }
    private struct Document: Decodable {
        let items: [Entry]
        let retiredSkills: [Named]?
        let legacyAdapters: [Named]?
    }
    var entries: [String: Entry] = [:]
    var statuses: [String: String] = [:]
    static func load(url: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.skills/catalog.json")) -> Self {
        guard let data = try? Data(contentsOf: url),
              let document = try? JSONDecoder().decode(Document.self, from: data) else { return Self() }
        var catalog = Self()
        for entry in document.items { catalog.entries[entry.name] = entry }
        for entry in document.retiredSkills ?? [] { catalog.statuses[entry.name] = "已退役" }
        for entry in document.legacyAdapters ?? [] { catalog.statuses[entry.name] = "兼容入口" }
        return catalog
    }
}
