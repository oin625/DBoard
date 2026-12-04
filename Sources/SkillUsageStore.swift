import Foundation
import Combine

struct SkillUsageCount: Codable, Equatable {
    var calls: Int = 0
    var reads: Int = 0
    var failures: Int = 0
    var last: String?
}

struct SkillUsageRemoteSkill: Codable, Equatable {
    let name: String
    let description: String
    let path: String
    let category: String
    let content: String?
}

struct SkillUsageAgentData: Codable, Equatable {
    var agent: String
    var available: Bool
    var complete: Bool
    var checkedAt: Double
    var mode: String
    var counts: [String: SkillUsageCount]
    var skills: [SkillUsageRemoteSkill]
    var error: String?

    static func empty(_ agent: String) -> Self {
        Self(agent: agent, available: false, complete: true, checkedAt: 0,
             mode: ["Pi", "CloudCLI"].contains(agent) ? "reads" : "calls", counts: [:], skills: [], error: nil)
    }

    func count(for item: SkillItem) -> SkillUsageCount? {
        let named = counts[item.name.isEmpty ? item.dir : item.name]
        let directory = counts[item.dir]
        if named != nil || directory != nil {
            return SkillUsageCount(calls: named?.calls ?? directory?.calls ?? 0,
                                   reads: directory?.reads ?? named?.reads ?? 0,
                                   failures: named?.failures ?? directory?.failures ?? 0,
                                   last: named?.last ?? directory?.last)
        }
        // A native cumulative file only covers the names actually recorded in it.
        return available && complete && mode != "cumulative" ? SkillUsageCount() : nil
    }
}

struct SkillUsageSnapshot: Codable, Equatable {
    var agents: [String: SkillUsageAgentData] = [:]
    static let order = ["Qwen", "Pi", "CloudCLI", "OpenCodeCLI", "Qoder CN"]
    var isIndexing: Bool { agents.values.contains { !$0.complete && $0.error == nil } }
    func agent(_ name: String) -> SkillUsageAgentData { agents[name] ?? .empty(name) }
}

/// UI reads the small published summary only. All process, log and database I/O is on one utility queue.
final class SkillUsageStore: ObservableObject {
    static let shared = SkillUsageStore()
    static let directory = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/DBoard/SkillUsage/v1")
    @Published private(set) var snapshot: SkillUsageSnapshot
    private let directory: URL
    private let queue = DispatchQueue(label: "dboard.skill-usage", qos: .utility)
    private var running = false
    private var lastRequest = Date.distantPast
    // Confined to queue; cursors are not decoded or reread during UI queries.
    private var states: [String: Data] = [:]
    private var attempts: [String: Date] = [:]

    init(directory: URL = SkillUsageStore.directory) {
        self.directory = directory
        snapshot = (try? Data(contentsOf: directory.appendingPathComponent("summary.json")))
            .flatMap { try? JSONDecoder().decode(SkillUsageSnapshot.self, from: $0) } ?? SkillUsageSnapshot()
    }

    private func stateURL(_ agent: String) -> URL {
        directory.appendingPathComponent(agent.replacingOccurrences(of: " ", with: "-").lowercased() + ".json")
    }

    func refresh(continuation: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.refresh(continuation: continuation) }
            return
        }
        guard !running, continuation || Date().timeIntervalSince(lastRequest) >= 30 else { return }
        running = true; lastRequest = Date()
        let previous = snapshot
        queue.async { [weak self] in
            guard let self else { return }
            var next = previous
            var more = false
            var localPublished = false
            try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
            let bridge = (try? Data(contentsOf: URL(fileURLWithPath: NSHomeDirectory() + "/.skills/cloudcli-bridge.json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let expectedHost = bridge?["expectedHost"] as? String
            // Local data has priority even if a cloud machine is offline.
            for agent in ["Qwen", "Pi", "Qoder CN", "CloudCLI", "OpenCodeCLI"] {
                let old = next.agent(agent)
                let remote = ["CloudCLI", "OpenCodeCLI"].contains(agent)
                let interval: TimeInterval = remote ? 300 : 60
                let last = self.attempts[agent] ?? Date(timeIntervalSince1970: old.checkedAt)
                let progressing = !old.complete && old.error == nil
                if !progressing && Date().timeIntervalSince(last) < interval { continue }
                if old.error != nil && Date().timeIntervalSince(last) < interval { continue }
                self.attempts[agent] = Date()
                if remote && !localPublished {
                    let localSnapshot = next
                    DispatchQueue.main.async { [weak self] in
                        if self?.snapshot != localSnapshot { self?.snapshot = localSnapshot }
                    }
                    localPublished = true
                }
                let input = self.states[agent] ?? (try? Data(contentsOf: self.stateURL(agent))) ?? Data("{}".utf8)
                var arguments = ["-c", SkillUsageCollector.source, agent]
                var executable = "/usr/bin/python3"
                if remote {
                    guard let host = expectedHost, !host.isEmpty else {
                        var failed = old; failed.error = "未配置云端主机绑定"; next.agents[agent] = failed
                        continue
                    }
                    executable = NSHomeDirectory() + "/.local/bin/hc"
                    arguments = ["exec", "--on", agent == "CloudCLI" ? "cloudcli" : "opencodecli",
                                 "--timeout", "15", "--stdin", "python3", "-c", SkillUsageCollector.source, agent, host]
                }
                let result = ProcessRunner.run(executable, arguments: arguments, timeout: remote ? 19 : 12, standardInput: input)
                if result.succeeded,
                   let object = try? JSONSerialization.jsonObject(with: result.stdout) as? [String: Any],
                   let summary = object["summary"],
                   let summaryData = try? JSONSerialization.data(withJSONObject: summary),
                   let collected = try? JSONDecoder().decode(SkillUsageAgentData.self, from: summaryData) {
                    self.states[agent] = result.stdout
                    next.agents[agent] = collected
                    do { try result.stdout.write(to: self.stateURL(agent), options: .atomic) }
                    catch { next.agents[agent]?.error = "统计已更新，但缓存保存失败" }
                    more = more || (object["hasMore"] as? Bool ?? false)
                } else {
                    var failed = old
                    failed.error = remote ? "云端暂不可用，保留上次缓存" : "日志暂不可读，保留上次缓存"
                    next.agents[agent] = failed
                }
            }
            if next != previous, let data = try? JSONEncoder().encode(next) {
                try? data.write(to: self.directory.appendingPathComponent("summary.json"), options: .atomic)
            }
            let published = next
            let continueIndexing = more
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.snapshot != published { self.snapshot = published }
                self.running = false
                if continueIndexing {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh(continuation: true) }
                }
            }
        }
    }
}
