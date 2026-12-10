import Foundation

/// 历史只在打开时间轴时读取；列表按刷新版本缓存，明细按需求版本缓存。
/// 使用车主组关联人员和需求流转记录补入历史需求占用。
actor ReqFlowHistoryStore {
    static let shared = ReqFlowHistoryStore()
    typealias Fetch = @Sendable (String) async throws -> Data

    struct Snapshot {
        let workload: ReqFlowWorkload
        let generated: String
        let readAt: Date
    }

    struct Entry: Decodable {
        let id: Int
        let reqNo: String?
        let reqName: String?
        let currentStatus: String?
        let currentStatusName: String?
        let devLeadName: String?
        let devTeam: String?
        let testTeam: String?
        let createTime: String?
        let finishTime: String?
        let launchTime: String?
        let onlineTime: String?
        let flowLog: [Flow]?

        struct Flow: Decodable {
            let operateTime: String?
            let fromStatusName: String?
            let toStatusName: String?
            let operatorName: String?
        }

        var version: String {
            [currentStatus, finishTime, launchTime, onlineTime, devLeadName, devTeam, testTeam].map { $0 ?? "" }.joined(separator: "|")
        }

        func overlaps(_ range: ReqFlowTimelineRange, calendar: Calendar = .current) -> Bool {
            if let created = createTime.flatMap({ PRDStartDevelopmentDraft.date(String($0.prefix(10))) }),
               created > range.end { return false }
            // 上线时间不等于结束时间；仅用正式完成时间排除已在范围前结束的需求。
            if currentStatus == "XQWC",
               let finished = finishTime.flatMap({ PRDStartDevelopmentDraft.date(String($0.prefix(10))) }),
               calendar.startOfDay(for: finished) < range.start { return false }
            return true
        }

        func item() -> BizPRDItem {
            func names(_ text: String?) -> [String] {
                (text ?? "").split(separator: ",").map(String.init)
            }
            return BizPRDItem(id: id, no: reqNo ?? "", name: reqName ?? "需求 \(id)",
                code: currentStatus ?? "", status: currentStatusName ?? "", pri: nil, dev: devLeadName,
                scopes: ["dept"], services: [], note: nil, docs: [],
                url: "https://ai.tmallyc.com/prd/index.html#detail/\(id)", desc: nil, value: nil,
                complexity: nil, confidence: nil, submitter: nil, owner: nil, pending: nil,
                devTeam: names(devTeam), testTeam: names(testTeam),
                submitTime: createTime.map { String($0.prefix(10)) },
                onlineTime: onlineTime.map { String($0.prefix(10)) },
                launchTime: launchTime.map { String($0.prefix(10)) }, tags: nil,
                flow: (flowLog ?? []).map {
                    BizFlowStep(t: String(($0.operateTime ?? "").prefix(16)),
                        from: $0.fromStatusName ?? "", to: $0.toStatusName ?? "", by: $0.operatorName ?? "")
                }, delivDocs: nil, files: nil, devProjects: nil)
        }
    }

    private struct Response<Value: Decodable>: Decodable {
        let success: Bool
        let data: Value?
        let total: Int?
        let message: String?
    }

    enum ReadError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let text): return text }
        }
    }

    private let fetch: Fetch
    private var catalog: (revision: String?, entries: [Entry], readAt: Date)?
    private var details: [Int: (version: String, revision: String?, item: BizPRDItem)] = [:]

    init(fetch: Fetch? = nil) {
        self.fetch = fetch ?? { path in try await Self.remote(path) }
    }

    func load(range: ReqFlowTimelineRange, revision: String?) async throws -> Snapshot {
        let entries: [Entry]
        let readAt: Date
        if let catalog, catalog.revision == revision {
            entries = catalog.entries
            readAt = catalog.readAt
        } else {
            var all: [Entry] = []
            var page = 1
            var seen = Set<Int>()
            while true {
                try Task.checkCancellation()
                let data = try await fetch("list?pageNum=\(page)&pageSize=100&roleDeptNoList=1004500")
                let response = try JSONDecoder().decode(Response<[Entry]>.self, from: data)
                guard response.success, let batch = response.data, let total = response.total else {
                    throw ReadError.message("历史列表读取失败，请刷新登录信息后重试。")
                }
                let added = batch.filter { seen.insert($0.id).inserted }
                all.append(contentsOf: added)
                if all.count >= total { break }
                guard !added.isEmpty else { throw ReadError.message("历史列表分页不完整，请重试。") }
                page += 1
            }
            try Task.checkCancellation()
            readAt = Date()
            catalog = (revision, all, readAt)
            entries = all
        }
        let candidates = entries.filter { $0.overlaps(range) }
        let related = ReqFlowWorkload(items: candidates.map { $0.item() })
        let relatedIDs = Set(related.members.flatMap { $0.items.map(\.id) })
        let needed = candidates.filter { relatedIDs.contains($0.id) }
        var items: [BizPRDItem] = []
        var missing: [Entry] = []
        for entry in needed {
            if let cached = details[entry.id], cached.version == entry.version,
               (entry.currentStatus == "XQWC" || cached.revision == revision) {
                items.append(cached.item)
            } else {
                missing.append(entry)
            }
        }
        // 固定四个并发请求；不因拖动日期、筛选人员或点击格子重复拉取明细。
        let fetch = self.fetch
        for offset in stride(from: 0, to: missing.count, by: 4) {
            try Task.checkCancellation()
            let batch = Array(missing[offset..<min(offset + 4, missing.count)])
            let loaded = try await withThrowingTaskGroup(of: (Int, String, BizPRDItem).self) { group in
                for entry in batch {
                    group.addTask {
                        let data = try await fetch("detail/\(entry.id)")
                        let response = try JSONDecoder().decode(Response<Entry>.self, from: data)
                        guard response.success, let detail = response.data, detail.id == entry.id else {
                            throw ReadError.message("历史需求明细读取失败，请重试。")
                        }
                        return (entry.id, entry.version, detail.item())
                    }
                }
                var result: [(Int, String, BizPRDItem)] = []
                for try await value in group { result.append(value) }
                return result
            }
            for (id, version, item) in loaded {
                details[id] = (version, revision, item)
                items.append(item)
            }
        }
        try Task.checkCancellation()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        // 重用缓存时保留读取日期，不能把旧状态当成新一天的实时占用。
        return Snapshot(workload: ReqFlowWorkload(items: items), generated: formatter.string(from: readAt), readAt: readAt)
    }

    private static func remote(_ path: String) async throws -> Data {
        guard let cookie = BizMapViewModel.readStatusCookie() else {
            throw ReadError.message("需求流尚未登录，请先更新登录信息。")
        }
        var request = URLRequest(url: URL(string: "https://ai.tmallyc.com/prd/api/requirement/" + path)!)
        request.timeoutInterval = 20
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ReadError.message("历史需求读取失败，请检查网络与登录信息。")
        }
        return data
    }
}
