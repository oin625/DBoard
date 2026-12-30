import SwiftUI

@MainActor
final class ReqFlowSync: ObservableObject {
    static let shared = ReqFlowSync()
    @Published private(set) var catalog: ReqFlowLocal.Catalog?
    @Published private(set) var scores = [Int: ReqFlowLocal.Scores]()
    @Published private(set) var failed = Set<Int>()
    @Published private(set) var message = "读取本机历史…"
    @Published private(set) var busy = false
    @Published private(set) var pendingEstimates = [Int: ReqFlowPendingEstimate]()
    @Published private(set) var estimating = false
    private let disk: ReqFlowLocal
    private let source: ReqFlowHistoryStore
    private var pendingRevision: String??
    private var priority = [Int]()
    private var estimateCache = [String: ReqFlowPendingGit.Snapshot]()
    private var repeatEstimate = false
    private var forcePending = false
    private var estimateTask: Task<Void, Never>?

    init(disk: ReqFlowLocal = .shared, source: ReqFlowHistoryStore = .shared) {
        self.disk = disk
        self.source = source
    }

    func prioritize(_ ids: [Int]) { priority = ids }

    func bootstrap(_ revision: String?) {
        Task {
            if catalog == nil {
                do { (catalog, scores) = try await disk.read() }
                catch { message = "本机历史库读写失败，请检查目录权限与可用空间"; return }
            }
            start(revision)
            if let catalog { estimatePending(catalog.entries) }
        }
    }

    func start(_ revision: String?, force: Bool = false) {
        if busy {
            pendingRevision = .some(revision)
            forcePending = forcePending || force
            return
        }
        busy = true
        Task {
            await sync(revision, force: force)
            busy = false
            if let catalog { estimatePending(catalog.entries) }
            if let next = pendingRevision {
                pendingRevision = nil
                let retry = forcePending
                forcePending = false
                if retry || next != revision { start(next, force: retry) }
            }
        }
    }

    func sync(_ revision: String?, force: Bool = false) async {
        do {
            if catalog == nil { (catalog, scores) = try await disk.read() }
            let now = Date()
            if force || catalog?.revision != revision || catalog?.includesActive != true
                || (catalog?.checked.timeIntervalSince(now) ?? -.infinity) <= -3600 {
                message = "正在核对已完成需求…"
                let entries: [ReqFlowHistoryStore.Entry]
                do { entries = try await source.scorable(revision: revision, refresh: true) }
                catch {
                    message = catalog == nil ? "历史读取失败，请检查网络和登录后刷新" : "更新失败，正在显示本机历史"
                    return
                }
                let updated = ReqFlowLocal.Catalog(entries: entries.map { row in
                    var copy = row
                    copy.flowLog = nil
                    return copy
                }, checked: now, revision: revision, includesActive: true)
                try await disk.save(updated)
                catalog = updated
            }
            guard let catalog else { return }
            failed.removeAll()
            var due = catalog.entries.filter { entry in
                if force && scores[entry.id]?.rows.contains(where: { $0.score == nil }) == true { return true }
                return scores[entry.id]?.due(entry, now: now) ?? true
            }
            let legacy = due.filter { entry in
                scores[entry.id]?.rows.contains { $0.score == nil && $0.estimateFieldsLoaded != true } ?? false
            }
            if !legacy.isEmpty {
                let legacyIDs = Set(legacy.map(\.id))
                due = legacy + due.filter { !legacyIDs.contains($0.id) }
            }
            var remaining = Dictionary(uniqueKeysWithValues: due.map { ($0.id, $0) })
            var order = Array(due.map(\.id).reversed().filter { id in !legacy.contains { $0.id == id } })
            var consecutiveFailures = 0
            while !remaining.isEmpty {
                message = "正在更新交付物 \(due.count - remaining.count)/\(due.count)"
                var batch = [ReqFlowHistoryStore.Entry]()
                if consecutiveFailures == 0 {
                    for entry in legacy where batch.count < 3 {
                        if let row = remaining.removeValue(forKey: entry.id) { batch.append(row) }
                    }
                }
                for id in priority where batch.count < 3 {
                    if let row = remaining.removeValue(forKey: id) { batch.append(row) }
                }
                while batch.count < 3, let id = order.popLast() {
                    if let row = remaining.removeValue(forKey: id) { batch.append(row) }
                }
                let source = self.source
                await withTaskGroup(of: (Int, ReqFlowLocal.Scores?).self) { group in
                    for entry in batch {
                        group.addTask { (entry.id, try? await Self.fetch(entry, source: source)) }
                    }
                    for await (id, result) in group {
                        guard let result else {
                            failed.insert(id); consecutiveFailures += 1; continue
                        }
                        do {
                            try await disk.save(result, id: id)
                            scores[id] = result
                            consecutiveFailures = 0
                        } catch { failed.insert(id); consecutiveFailures += 1 }
                    }
                }
                if consecutiveFailures >= 6 { break }
            }
            message = failed.isEmpty ? "仅保存在本机 · 列表核对于 \(catalog.checked.formatted())" : "\(failed.count + remaining.count) 项未更新，保留本机记录 · 点击刷新重试"
        } catch { message = "本机历史库读写失败，请检查目录权限与可用空间" }
    }

    func estimatePending(_ entries: [ReqFlowHistoryStore.Entry]) {
        guard estimateTask == nil else {
            repeatEstimate = true
            return
        }
        var jobs = [(key: Int, row: ReqFlowHistoryStore.Delivery)]()
        for entry in entries {
            for row in scores[entry.id]?.rows ?? [] where row.score == nil {
                guard let rowID = row.id else { continue }
                jobs.append((rowID, row))
            }
        }
        guard !jobs.isEmpty else { return }
        estimating = true
        estimateTask = Task { [weak self] in
            for offset in stride(from: 0, to: jobs.count, by: 2) {
                let batch = Array(jobs[offset..<min(offset + 2, jobs.count)])
                let cache = self?.estimateCache ?? [:]
                let results = await withTaskGroup(of: (Int, ReqFlowPendingEstimate, [String: ReqFlowPendingGit.Snapshot]).self) { group in
                    for job in batch {
                        group.addTask {
                            var lines = [String: ReqFlowPendingGit.RepoLines]()
                            var fetched = [String: ReqFlowPendingGit.Snapshot]()
                            for project in job.row.declaredProjects where project.project.caseInsensitiveCompare(ReqFlowPendingEstimate.excludedProject) != .orderedSame {
                                let cacheKey = "\(project.project.lowercased())|\(project.branch)"
                                if let snapshot = await ReqFlowPendingGit.addedLines(project: project.project, branch: project.branch,
                                                                                   cached: cache[cacheKey]) {
                                    fetched[cacheKey] = snapshot
                                    lines[project.project.lowercased()] = snapshot.lines
                                }
                            }
                            let authorID = ReqFlowPendingEstimate.authorID(from: job.row.authorName)
                            return (job.key, ReqFlowPendingEstimate(row: job.row, repoLines: lines, authorID: authorID), fetched)
                        }
                    }
                    var collected = [(Int, ReqFlowPendingEstimate, [String: ReqFlowPendingGit.Snapshot])]()
                    for await result in group { collected.append(result) }
                    return collected
                }
                guard let self else { break }
                for (key, estimate, fetched) in results {
                    self.pendingEstimates[key] = estimate
                    self.estimateCache.merge(fetched) { _, new in new }
                }
            }
            self?.estimating = false
            self?.estimateTask = nil
            if let self, self.repeatEstimate {
                self.repeatEstimate = false
                self.estimatePending(self.catalog?.entries ?? [])
            }
        }
    }

    nonisolated private static func fetch(_ entry: ReqFlowHistoryStore.Entry, source: ReqFlowHistoryStore) async throws -> ReqFlowLocal.Scores {
        let rows = try await source.deliveries(entry.id)
        return .init(rows: rows, checked: Date(), version: entry.version)
    }

    func refresh(_ entry: ReqFlowHistoryStore.Entry) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await Self.fetch(entry, source: source)
            try await disk.save(result, id: entry.id)
            scores[entry.id] = result
            failed.remove(entry.id)
            message = "该需求的交付物已更新"
        } catch { failed.insert(entry.id); message = "更新失败，保留本机记录" }
    }
}
