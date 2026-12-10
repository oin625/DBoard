import Foundation
import Combine

struct ArchivedDemand: Identifiable {
    let block: [String]
    let original: [String]?
    let priority: ItemPriority
    let id: String

    init(block: [String], original: [String]?, priority: ItemPriority, item: DItem) {
        self.block = block
        self.original = original
        self.priority = priority
        self.item = item
        // Identity is immutable: do not hash the full history on every layout pass.
        self.id = ContentRevision.hash(block.joined(separator: "\n"))
    }
    var projection: [String]? {
        guard original != nil else { return nil }
        return try? DemandOverview.archiveBlock(block)
    }
    var projectionID: String? {
        projection.map { ContentRevision.hash($0.joined(separator: "\n")) }
    }
    let item: DItem
    var completedDate: String? {
        guard let range = block[0].range(of: #"✅[0-9]{4}-[0-9]{2}-[0-9]{2}"#, options: .regularExpression) else { return nil }
        return String(block[0][range].dropFirst())
    }

    func newDraft(id: String) throws -> DItemDraft {
        let previous = item
        let number = (previous.version?.number ?? 1) + 1
        let version = DemandVersion(number: number, parentID: previous.id,
            rootID: previous.version?.rootID ?? previous.id, parentTitle: previous.displayTitle,
            sourceRevision: self.id, background: try DemandVersion.baseline(item: previous, block: block),
            repositories: try DemandVersion.repositoryHints(block, item: previous))
        guard version.isValid else { throw DemandVersion.ReadError.invalid }
        var draft = DItemDraft(newID: id, priority: priority)
        draft.kind = previous.kind
        let title = previous.displayTitle.replacingOccurrences(of: #"\s+[0-9]+\.0$"#, with: "", options: .regularExpression)
        draft.name = title + " " + version.label
        draft.project = previous.project
        draft.branch = previous.branch == "待定" ? "" : (previous.branch ?? "")
        let spell = DemandPromptSections(stored: previous.prompt)
        draft.promptSections = DemandPromptSections(codeEntry: spell.codeEntry, materials: spell.materials)
        draft.version = version
        draft.chatLinks = previous.chatLinks
        return draft
    }
}

enum DemandArchive {
    enum ReadError: LocalizedError {
        case invalid, missingNode, remote
        var errorDescription: String? {
            switch self {
            case .invalid: return "归档内容无法读取，已保留上次记录"
            case .missingNode: return "尚未配置归档文档，可先查看本机保留的归档"
            case .remote: return "读取钉钉归档失败，当前保留上次记录；可重试"
            }
        }
    }

    static func parse(_ markdown: String) throws -> [ArchivedDemand] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var records: [ArchivedDemand] = []
        var priority: ItemPriority = .p1
        var index = 0
        while index < lines.count {
            for value in ItemPriority.allCases where lines[index].hasPrefix(value.sectionPrefix) { priority = value }
            guard lines[index].range(of: #"^### [DP][0-9]{3,}(?=【|\s|$)"#, options: .regularExpression) != nil else {
                index += 1; continue
            }
            let start = index
            index += 1
            while index < lines.count && !lines[index].hasPrefix("### ") &&
                !lines[index].hasPrefix("## ") && lines[index] != "---" { index += 1 }
            var block = Array(lines[start..<index])
            while block.count > 1, let last = block.last, last.trimmed.isEmpty, !last.hasPrefix("    ") { block.removeLast() }
            // The completion stamp belongs to the archive, not the requirement's title.
            block[0] = block[0].replacingOccurrences(of: #"\s*✅[0-9]{4}-[0-9]{2}-[0-9]{2}"#,
                with: "", options: .regularExpression)
            let parsed = CacheParser.parse(content: priority.sectionPrefix + "\n" + block.joined(separator: "\n")).items
            guard parsed.count == 1 else { throw ReadError.invalid }
            guard parsed[0].status == .completed else { continue }
            // Keep the exact archive snapshot (including completion stamp) as identity.
            let rawBlock = Array(lines[start..<(start + block.count)])
            records.append(ArchivedDemand(block: rawBlock, original: nil, priority: priority, item: parsed[0]))
        }
        var seen = Set<String>()
        return records.reversed().filter { seen.insert($0.id).inserted }
    }

    static func decodeResponse(_ data: Data) throws -> String {
        guard BusinessResponse.succeeded(data),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let markdown = object["markdown"] as? String else { throw ReadError.remote }
        return markdown
    }

    static func readRemote() throws -> String {
        guard let node = DItemStore.archiveNodeID else { throw ReadError.missingNode }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = NSHomeDirectory() + "/.qoderwork/bin:" + NSHomeDirectory() +
            "/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin")
        let result = ProcessRunner.run("/usr/bin/env", arguments: ["dws", "doc", "read", "--node", node],
                                       environment: environment, timeout: 45)
        guard result.succeeded else { throw ReadError.remote }
        return try decodeResponse(result.stdout)
    }

    static func merged(_ remote: [ArchivedDemand], journal: ArchiveJournal) -> [ArchivedDemand] {
        var covered = Set<String>()
        let local: [ArchivedDemand] = journal.entries.values.sorted { $0.createdAt > $1.createdAt }.compactMap { entry in
            guard entry.state != .submitted,
                  let archive = try? parse((entry.priority ?? .p1).sectionPrefix + "\n" + entry.archived.joined(separator: "\n")).first,
                  covered.insert(archive.id).inserted else { return nil }
            let record = ArchivedDemand(block: archive.block, original: entry.original, priority: archive.priority, item: archive.item)
            if let projection = record.projectionID { covered.insert(projection) }
            return record
        }
        func normalized(_ block: [String]) -> [String] {
            block.map {
                $0.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\["#, with: "[")
                    .replacingOccurrences(of: #"\]"#, with: "]")
            }
        }
        return local + remote.filter { record in
            guard !covered.contains(record.id) else { return false }
            let matches = local.filter { candidate in
                candidate.item.id == record.item.id && candidate.completedDate == record.completedDate &&
                (normalized(candidate.block) == normalized(record.block) ||
                 candidate.projection.map { normalized($0) == normalized(record.block) } == true)
            }
            return matches.count != 1
        }
    }
}

struct ArchivedCodeReview: Codable, Identifiable {
    let itemID: String
    let sourceRevision: String
    let summary: String
    let details: String
    let eventID: String
    var id: String { itemID + "-" + eventID }

    enum CodingKeys: String, CodingKey {
        case itemID = "id", sourceRevision = "source_revision", summary, details, eventID = "event_id"
    }

    struct File: Decodable { let version: Int; let records: [ArchivedCodeReview] }
}

final class DemandArchiveStore: ObservableObject {
    @Published private(set) var records: [ArchivedDemand] = []
    @Published private(set) var reviewNotes: [ArchivedCodeReview] = []
    var cacheURL: URL { cache }
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var readAt: Date?
    private let cache: URL
    private let journalURL: URL
    private let allowsRemote: Bool
    private let remoteReader: () throws -> String
    private let workQueue = DispatchQueue(label: "dboard.archive.read", qos: .userInitiated)
    private(set) var localReadPending = false
    private var generation: UInt64 = 0
    private var loadedVersion: LocalVersion?
    private var lastRefreshStarted: Date?

    private struct FileVersion: Equatable {
        let modified: Date?
        let size: UInt64?
        let inode: UInt64?

        init(_ url: URL) {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            modified = attributes?[.modificationDate] as? Date
            size = (attributes?[.size] as? NSNumber)?.uint64Value
            inode = (attributes?[.systemFileNumber] as? NSNumber)?.uint64Value
        }
    }

    private struct LocalVersion: Equatable {
        let cache: FileVersion
        let journal: FileVersion
        let reviews: FileVersion

        init(cache: URL, journal: URL) {
            self.cache = FileVersion(cache)
            self.journal = FileVersion(journal)
            reviews = FileVersion(cache.deletingLastPathComponent().appendingPathComponent("dboard-archive-code-reviews.json"))
        }
    }

    private struct Snapshot {
        let version: LocalVersion
        let records: [ArchivedDemand]
        let reviews: [ArchivedCodeReview]
        let error: String?
        let readAt: Date?
    }

    init(cache: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/dboard-archive-cache.md"),
         journalURL: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/dboard-archive-journal.json"),
         allowsRemote: Bool = true, remoteReader: @escaping () throws -> String = DemandArchive.readRemote) {
        self.cache = cache; self.journalURL = journalURL; self.allowsRemote = allowsRemote
        self.remoteReader = remoteReader
        // The production store is created while the home is rendering.
        // Explicit offline stores retain synchronous loading for callers that need a snapshot.
        if allowsRemote { loadLocalIfNeeded() }
        else { reloadLocal() }
    }

    func review(for record: ArchivedDemand) -> ArchivedCodeReview? {
        let notes = reviewNotes.filter { $0.itemID == record.item.id }
        if let exact = notes.last(where: { $0.sourceRevision == record.id }) { return exact }
        guard !notes.isEmpty, let projection = record.projectionID,
              !records.contains(where: { $0.id != record.id && ($0.id == projection || $0.projectionID == projection) }) else { return nil }
        return notes.last { $0.sourceRevision == projection }
    }

    private static func readSnapshot(cache: URL, journalURL: URL, fallback: [ArchivedDemand], version: LocalVersion) -> Snapshot {
        let reviewURL = cache.deletingLastPathComponent().appendingPathComponent("dboard-archive-code-reviews.json")
        let reviews: [ArchivedCodeReview]
        if let data = try? Data(contentsOf: reviewURL),
           let file = try? JSONDecoder().decode(ArchivedCodeReview.File.self, from: data), file.version == 1 {
            reviews = file.records
        } else { reviews = [] }
        let journal = ArchiveJournal(url: journalURL)
        var remote = fallback
        var readError: String?
        do {
            remote = FileManager.default.fileExists(atPath: cache.path)
                ? try DemandArchive.parse(String(contentsOf: cache, encoding: .utf8)) : []
        } catch { readError = error.localizedDescription }
        return Snapshot(version: version, records: DemandArchive.merged(remote, journal: journal), reviews: reviews,
            error: !journal.readable ? "本机归档恢复记录无法读取；当前仅显示可读取的归档" : readError,
            readAt: version.cache.modified)
    }

    private func apply(_ snapshot: Snapshot) {
        loadedVersion = snapshot.version
        records = snapshot.records
        reviewNotes = snapshot.reviews
        error = snapshot.error
        readAt = snapshot.readAt
    }

    /// Used after an explicit local mutation when its caller needs the updated snapshot immediately.
    func reloadLocal() {
        let version = LocalVersion(cache: cache, journal: journalURL)
        guard loadedVersion != version else { return }
        generation &+= 1
        localReadPending = false
        apply(Self.readSnapshot(cache: cache, journalURL: journalURL, fallback: records, version: version))
    }

    /// Navigation never reads or parses files on the UI thread, and unchanged files publish nothing.
    func loadLocalIfNeeded() {
        guard !localReadPending else { return }
        localReadPending = true
        generation &+= 1
        let request = generation
        let cache = self.cache, journalURL = self.journalURL
        let knownVersion = loadedVersion, fallback = records
        workQueue.async { [weak self] in
            let version = LocalVersion(cache: cache, journal: journalURL)
            let snapshot = knownVersion == version ? nil
                : Self.readSnapshot(cache: cache, journalURL: journalURL, fallback: fallback, version: version)
            let stable = version == LocalVersion(cache: cache, journal: journalURL)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == request else { return }
                self.localReadPending = false
                guard stable else { self.loadLocalIfNeeded(); return }
                if let snapshot { self.apply(snapshot) }
            }
        }
    }

    /// Automatic visits share a five-minute refresh window; the refresh button always forces a request.
    func refreshIfNeeded(now: Date = Date()) {
        loadLocalIfNeeded()
        guard lastRefreshStarted.map({ now.timeIntervalSince($0) < 300 }) != true else { return }
        refresh(now: now)
    }

    func refresh(now: Date = Date()) {
        loadLocalIfNeeded()
        guard allowsRemote, !loading else { return }
        lastRefreshStarted = now
        loading = true
        let request = generation
        let cache = self.cache, journalURL = self.journalURL, fallback = records
        let reader = remoteReader
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try reader() }
            guard let self else { return }
            self.workQueue.async { [weak self] in
                let prepared = Result { () throws -> Snapshot in
                    let content = try result.get()
                    // Validate before replacing a good offline cache.
                    _ = try DemandArchive.parse(content)
                    try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try content.write(to: cache, atomically: true, encoding: .utf8)
                    let version = LocalVersion(cache: cache, journal: journalURL)
                    return Self.readSnapshot(cache: cache, journalURL: journalURL, fallback: fallback, version: version)
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.loading = false
                    do {
                        let snapshot = try prepared.get()
                        for kind in DemandKind.allCases {
                            let maximum = snapshot.records.filter { $0.item.id.hasPrefix(kind.idPrefix) }
                                .compactMap { DemandNumbering.number($0.item.id) }.max() ?? 0
                            if maximum > UserDefaults.standard.integer(forKey: kind.counterKey) {
                                UserDefaults.standard.set(maximum, forKey: kind.counterKey)
                            }
                        }
                        // A local mutation during the remote read wins; reload the merged files in the background.
                        guard self.generation == request else { self.loadLocalIfNeeded(); return }
                        self.apply(snapshot)
                    } catch { self.error = error.localizedDescription }
                }
            }
        }
    }
}
