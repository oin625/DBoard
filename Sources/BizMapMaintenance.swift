import SwiftUI

/// A weekly action keeps the delivery identity even if its eventual classification changes.
struct BizMapChange: Codable, Identifiable, Equatable {
    var id: String
    var requirement: String
    var week: String
    var domain: String
    var scene: String
    var route: String
    var step: String
    var action: String
    var detail: String
    var evidence: String
    var question: String
    var completedAt: String?
    var service: String?
    var entry: String?
    var result: String?
    var status: String
    var review: String?
    var fullEvidenceReviewed: Bool?
    var needsReview: Bool { review == nil || (fullEvidenceReviewed != true && review?.contains("截断") == true) }
    var title: String?
    var group: String { String(id.split(separator: "/").dropLast().joined(separator: "/")) }
}

struct BizMapSourceGap: Codable, Identifiable, LocalizedError {
    let id, week, requirement, title: String
    let projects: [String]
    let detail: String
    var errorDescription: String? { "缺少源码：" + projects.joined(separator: "、") }
    var ready: Bool {
        projects.allSatisfy { FileManager.default.fileExists(atPath: BizMapAnalysis.root.appendingPathComponent($0).appendingPathComponent(".git").path) }
    }
}

struct BizMapLedger: Codable {
    var sourceGaps: [String: BizMapSourceGap]?
    var missingSources: [BizMapSourceGap] { (sourceGaps ?? [:]).values.sorted { $0.id > $1.id } }
    mutating func recordScan(week: String, entries: [ReqFlowHistoryStore.Entry]) {
        scannedCounts = (scannedCounts ?? [:]).merging([week: entries.count]) { _, count in count }
        let active = Set(entries.map { "\(week)/\($0.id)" })
        sourceGaps = sourceGaps?.filter { $0.value.week != week || active.contains($0.key) }
    }
    var checkedWeeks = Set<String>()
    var processed = Set<String>()
    var changes: [BizMapChange] = []
    var scopeNotes: [String: String] = [:]
    var gaps: [String: String]?
    var reviewErrors: [String: String]?
    var lastCheck: Date?
    var scannedCounts: [String: Int]?
    var pending: [BizMapChange] { changes.filter { $0.status == "pending" } }
    var groups: [String: [BizMapChange]] { Dictionary(grouping: pending, by: \.group) }

    var domains: [BizMapDomain] {
        var result = BizMapDomain.inventory
        for change in changes where change.status == "applied" {
            if result.contains(where: { $0.scenes.contains { $0.name == change.scene } }) { continue }
            let scene = BizMapScene(change.scene, change.action)
            if let i = result.firstIndex(where: { $0.name == change.domain }) {
                let domain = result[i]
                result[i] = BizMapDomain(name: domain.name, icon: domain.icon, color: domain.color, scenes: domain.scenes + [scene])
            } else {
                result.append(BizMapDomain(name: change.domain, icon: "square.grid.2x2", color: .indigo, scenes: [scene]))
            }
        }
        return result
    }

    func routes(_ scene: String) -> [BizMapRoute] {
        var routes = BizMapRoute.forScene(scene)
        let applied = changes.filter { $0.status == "applied" && $0.scene == scene }
        for change in applied.sorted(by: { ($0.completedAt ?? $0.week) < ($1.completedAt ?? $1.week) }) {
            let routeIndex = routes.firstIndex { $0.name == change.route }
            let previous = routeIndex.map { routes[$0] }
            var steps = previous?.steps ?? []
            let stepIndex = steps.firstIndex { $0.name == change.step }
            let old = stepIndex.map { steps[$0] }
            let node = BizMapStep(change.step, old?.icon ?? "arrow.triangle.branch", change.service ?? old?.service ?? "交付变更", change.entry ?? old?.entry ?? change.requirement,
                change.detail + "\n\n" + change.requirement + " · " + change.evidence,
                result: change.result ?? old?.result, asyncInput: old?.asyncInput ?? false, inputLabel: old?.inputLabel, destinationScene: old?.destinationScene)
            if let stepIndex { steps[stepIndex] = node } else { steps.append(node) }
            let route = BizMapRoute(name: change.route, steps: steps, boundary: previous?.boundary)
            if let routeIndex { routes[routeIndex] = route } else { routes.append(route) }
        }
        return routes
    }

    var catalog: String {
        domains.flatMap { domain in domain.scenes.map { scene in
            let branches = routes(scene.id).map { "\($0.name) [" + $0.steps.map(\.name).joined(separator: "、") + "]" }
            return "\(domain.name) / \(scene.name)（\(scene.items.joined(separator: "、"))） " + branches.joined(separator: "；") + " " + (scopeNotes[scene.id] ?? "")
        } }.joined(separator: "\n")
    }
}

@MainActor
final class BizMapMaintenance: ObservableObject {
    static let shared = BizMapMaintenance()
    @Published private(set) var ledger = BizMapLedger()
    @Published private(set) var message = ""
    @Published private(set) var running = false
    private var timer: Timer?
    private var nextAutomaticCheck: Date?
    private var readable = true
    private let url: URL

    init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/dboard/business-map.json")) {
        self.url = url
        if FileManager.default.fileExists(atPath: url.path) {
            do { ledger = try JSONDecoder().decode(BizMapLedger.self, from: Data(contentsOf: url)) }
            catch { readable = false; message = "周更记录读取失败：\(error.localizedDescription)" }
        }
    }

    private func save(_ value: BizMapLedger) throws {
        guard readable else { throw BizMapFailure(message) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var value = value
        let pending = Set(value.groups.keys)
        value.reviewErrors = value.reviewErrors?.filter { pending.contains($0.key) }
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        ledger = value
        try exportCatalog(value)
    }

    private func exportCatalog(_ value: BizMapLedger) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let body = value.domains.flatMap { domain in domain.scenes.flatMap { scene in value.routes(scene.name).map { route in
            "## \(domain.name) / \(scene.name) / \(route.name)\n" + route.steps.map { "- \($0.name) · \($0.service) · \($0.entry) · \($0.detail)" }.joined(separator: "\n")
        } } }.joined(separator: "\n\n")
        try body.write(to: url.deletingLastPathComponent().appendingPathComponent("business-map.md"), atomically: true, encoding: .utf8)
    }

    func confirm(_ rows: [BizMapChange], reason: String) {
        guard !running, let first = rows.first, !reason.trimmed.isEmpty else { return }
        var next = ledger
        for row in rows {
            guard row.group == first.group, row.status == "pending", let index = next.changes.firstIndex(of: row),
                  ![row.domain, row.scene, row.route].contains(where: { $0.trimmed.isEmpty }),
                  !next.domains.contains(where: { $0.name != row.domain && $0.scenes.contains(where: { $0.name == row.scene }) }) else {
                message = "请检查候选归属是否完整、是否与现有业务域冲突，或刷新后重试。"; return
            }
            next.changes[index].status = "applied"
        }
        for scene in Set(rows.map(\.scene)) {
            next.scopeNotes[scene] = [next.scopeNotes[scene], reason.trimmed].compactMap { $0 }.joined(separator: "\n")
        }
        do { try save(next); message = "\(first.requirement) 已入图 \(rows.count) 项" } catch { message = error.localizedDescription }
    }

    func recheck(_ group: String) {
        guard !running else { return }
        running = true
        Task { await review(group); running = false }
    }

    private func review(_ group: String) async {
        let snapshot = ledger
        guard let rows = snapshot.groups[group], let first = rows.first else { return }
        message = "正在复核 \(first.requirement) 的 \(rows.count) 项变更…"
        do {
            let results = try await Task.detached { try BizMapAnalysis.review(rows, ledger: snapshot) }.value
            var next = ledger
            for (row, result) in zip(rows, results) {
                if let index = next.changes.firstIndex(of: row) { next.changes[index] = result }
            }
            next.reviewErrors?.removeValue(forKey: group)
            try save(next)
            message = "\(first.requirement) 已复核，仍需确认 \(next.groups[group]?.count ?? 0) 项"
        } catch {
            var next = ledger
            var errors = next.reviewErrors ?? [:]; errors[group] = error.localizedDescription; next.reviewErrors = errors
            message = "复核失败：\(error.localizedDescription)"
            do { try save(next) } catch { message = error.localizedDescription }
        }
    }

    func resolve(_ change: BizMapChange, status: String, domain: String, scene: String, route: String, rule: String) {
        guard !running else { return }
        guard let i = ledger.changes.firstIndex(where: { $0.id == change.id }) else { return }
        var next = ledger
        if status == "applied" {
            guard ![domain, scene, route, rule].contains(where: { $0.trimmed.isEmpty }),
                  !ledger.domains.contains(where: { $0.name != domain && $0.scenes.contains(where: { $0.name == scene }) }) else {
                message = "请填写归属、分支和判断依据，并核对场景所属业务域。"; return
            }
            next.changes[i].domain = domain; next.changes[i].scene = scene; next.changes[i].route = route
            next.scopeNotes[scene] = [next.scopeNotes[scene], rule].compactMap { $0 }.joined(separator: "\n")
        }
        next.changes[i].status = status
        do { try save(next) } catch { message = error.localizedDescription }
    }

    static func week(now: Date, calendar: Calendar = .current) -> (String, String) {
        let today = calendar.startOfDay(for: now)
        let monday = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: today) + 5) % 7), to: today)!
        let start = calendar.date(byAdding: .day, value: -7, to: monday)!
        let format = DateFormatter(); format.calendar = calendar; format.timeZone = calendar.timeZone
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"
        return (format.string(from: start), format.string(from: monday))
    }

    func start() {
        if readable { do { try exportCatalog(ledger) } catch { message = error.localizedDescription } }
        guard timer == nil else { return }
        tick(scheduled: true)
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in Task { @MainActor in self.tick(scheduled: true) } }
    }

    static func canRunAutomatically(now: Date, retryAfter: Date? = nil, calendar: Calendar = .current) -> Bool {
        if let retryAfter, now < retryAfter { return false }
        guard calendar.component(.weekday, from: now) == 2 else { return true }
        return calendar.component(.hour, from: now) >= 17
    }

    func tick(scheduled: Bool = false) {
        let now = Date()
        if scheduled && !Self.canRunAutomatically(now: now, retryAfter: nextAutomaticCheck) { return }
        let (start, end) = Self.week(now: now)
        let sourceWeeks = Set(ledger.missingSources.map(\.week))
        let retryWeeks = Set(ledger.missingSources.filter { !scheduled || $0.ready }.map(\.week))
        let historical = ledger.checkedWeeks.union((ledger.gaps ?? [:]).keys).union(sourceWeeks)
        var pending = Set((ledger.gaps ?? [:]).keys).union(retryWeeks)
        if var previous = historical.max().flatMap(PRDStartDevelopmentDraft.date) {
            while let monday = Calendar.current.date(byAdding: .day, value: 14, to: previous) {
                let period = Self.week(now: monday)
                guard period.0 <= start else { break }
                pending.insert(period.0)
                previous = Calendar.current.date(byAdding: .day, value: -7, to: monday)!
            }
        }
        var periods = pending.filter { $0 < start && (!ledger.checkedWeeks.contains($0) || retryWeeks.contains($0)) }.sorted().compactMap { key -> (String, String)? in
            guard let date = PRDStartDevelopmentDraft.date(key), let next = Calendar.current.date(byAdding: .day, value: 7, to: date) else { return nil }
            return Self.week(now: next)
        }
        if !scheduled || !ledger.checkedWeeks.contains(start) || retryWeeks.contains(start) { periods.append((start, end)) }
        guard readable, !running, !periods.isEmpty || ledger.pending.contains(where: \.needsReview) else { return }
        nextAutomaticCheck = now.addingTimeInterval(3600)
        running = true
        message = "正在检查需求交付…"
        Task {
            defer { running = false }
            let backlog = ledger.groups.filter { $0.value.contains(where: \.needsReview) }.keys.sorted()
            for group in backlog { await review(group) }
            for (start, end) in periods {
                message = "正在读取 \(start) 当周完成的需求…"
                do { try await check(start: start, end: end) }
                catch {
                    var next = ledger
                    next.checkedWeeks.remove(start)
                    next.lastCheck = Date()
                    var issues = next.gaps ?? [:]; issues[start] = error.localizedDescription; next.gaps = issues
                    do { try save(next) } catch { message = error.localizedDescription; return }
                    message = error.localizedDescription
                }
            }
        }
    }

    private func check(start: String, end: String) async throws {
        let entries = try await Task.detached { try BizMapAnalysis.completed(start: start, end: end) }.value
        var scanned = ledger
        scanned.recordScan(week: start, entries: entries)
        try save(scanned)
        var gaps: [String] = []
        for (index, entry) in entries.enumerated() {
            let key = "\(start)/\(entry.id)"
            guard !ledger.processed.contains(key) else { continue }
            message = "正在核对 \(start) 当周交付（\(index + 1)/\(entries.count)）…"
            let snapshot = ledger
            do {
                var changes = try await Task.detached { try BizMapAnalysis.delivery(entry, week: start, ledger: snapshot) }.value
                for i in changes.indices { changes[i].completedAt = entry.finishTime }
                var next = ledger
                next.changes += changes
                next.processed.insert(key)
                next.sourceGaps?.removeValue(forKey: key)
                try save(next)
                if changes.contains(where: { $0.status == "pending" }) { await review(key) }
            } catch let gap as BizMapSourceGap {
                var next = ledger
                next.sourceGaps = (next.sourceGaps ?? [:]).merging([key: gap]) { _, latest in latest }
                try save(next)
            } catch {
                var next = ledger
                if next.sourceGaps?.removeValue(forKey: key) != nil { try save(next) }
                gaps.append("\(entry.reqNo ?? String(entry.id)) \(entry.reqName ?? "")：\(error.localizedDescription)")
            }
        }
        guard gaps.isEmpty else { throw BizMapFailure(gaps.joined(separator: "\n")) }
        var next = ledger
        next.lastCheck = Date()
        next.checkedWeeks.insert(start)
        next.gaps?.removeValue(forKey: start)
        try save(next)
        let missing = next.missingSources.filter { $0.week == start }.count
        message = "\(start) 当周已扫描 \(entries.count) 个需求，\(missing) 个待补源码"
    }
}

struct BizMapFailure: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
