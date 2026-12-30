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

    struct Entry: Codable {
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
        var flowLog: [Flow]?

        struct Flow: Codable {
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

    struct Delivery: Codable {
        let id: Int?
        let authorName: String?
        let createTime: String?
        let deliverableScore: String?
        let deliverableDevProject: String?
        let deliverableScoreRemark: String?
        let estimateFieldsLoaded: Bool?
        enum CodingKeys: String, CodingKey {
            case id, authorName, createTime, deliverableScore, deliverableDevProject, deliverableScoreRemark, estimateFieldsLoaded
        }
        init(id: Int?, authorName: String?, createTime: String?, deliverableScore: String?,
             deliverableDevProject: String? = nil, deliverableScoreRemark: String? = nil) {
            self.id = id
            self.authorName = authorName
            self.createTime = createTime
            self.deliverableScore = deliverableScore
            self.deliverableDevProject = deliverableDevProject
            self.deliverableScoreRemark = deliverableScoreRemark
            self.estimateFieldsLoaded = true
        }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decodeIfPresent(Int.self, forKey: .id)
            authorName = try container.decodeIfPresent(String.self, forKey: .authorName)
            createTime = try container.decodeIfPresent(String.self, forKey: .createTime)
            deliverableScore = try container.decodeIfPresent(String.self, forKey: .deliverableScore)
            deliverableDevProject = try container.decodeIfPresent(String.self, forKey: .deliverableDevProject)
            deliverableScoreRemark = try container.decodeIfPresent(String.self, forKey: .deliverableScoreRemark)
            estimateFieldsLoaded = try container.decodeIfPresent(Bool.self, forKey: .estimateFieldsLoaded)
                ?? container.contains(.deliverableDevProject)
        }
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(id, forKey: .id)
            try container.encodeIfPresent(authorName, forKey: .authorName)
            try container.encodeIfPresent(createTime, forKey: .createTime)
            try container.encodeIfPresent(deliverableScore, forKey: .deliverableScore)
            try container.encode(deliverableDevProject ?? "", forKey: .deliverableDevProject)
            try container.encode(deliverableScoreRemark ?? "", forKey: .deliverableScoreRemark)
            try container.encode(true, forKey: .estimateFieldsLoaded)
        }
        var score: String? {
            let value = deliverableScore?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : value
        }
        var declaredProjects: [(project: String, branch: String)] {
            (deliverableDevProject ?? "").split(whereSeparator: { $0 == ";" || $0 == "," || $0 == "；" || $0 == "，" }).compactMap { piece in
                let parts = piece.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { return nil }
                let project = parts[0].trimmingCharacters(in: .whitespaces)
                let branch = parts[1].trimmingCharacters(in: .whitespaces)
                guard !project.isEmpty, !branch.isEmpty else { return nil }
                return (project, branch)
            }
        }
    }

    func deliveries(_ id: Int) async throws -> [Delivery] {
        let raw = try await fetch("deliverable/list/\(id)")
        let result = try JSONDecoder().decode(Response<[String: [Delivery]]>.self, from: raw)
        guard result.success, let rows = result.data?["3"] else {
            throw ReadError.message("交付物读取失败")
        }
        return rows
    }

    func completed(revision: String?, refresh: Bool = false) async throws -> [Entry] {
        if refresh { catalog = nil }
        let entries = try await history(revision: revision).entries
        return entries.filter { $0.currentStatus == "XQWC" }.sorted {
            ($0.finishTime ?? "", $0.id) > ($1.finishTime ?? "", $1.id)
        }
    }

    /// 预估口径：开发完成及其之后（测试、验收、承接人验收完成、需求完成）且未关闭的需求；
    /// 已驳回、已取消、暂停和仍在开发中的需求不计。
    static let scorableStatuses: Set<String> = ["KFWC", "CSZ", "YCS", "CSWC", "CPYSZ", "CPYSWC", "XQWC"]

    func scorable(revision: String?, refresh: Bool = false) async throws -> [Entry] {
        if refresh { catalog = nil }
        let entries = try await history(revision: revision).entries
        return entries.filter { Self.scorableStatuses.contains($0.currentStatus ?? "") }.sorted {
            ($0.finishTime ?? "", $0.id) > ($1.finishTime ?? "", $1.id)
        }
    }

    private func history(revision: String?) async throws -> (entries: [Entry], readAt: Date) {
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
        return (entries, readAt)
    }

    func load(range: ReqFlowTimelineRange, revision: String?) async throws -> Snapshot {
        let (entries, readAt) = try await history(revision: revision)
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

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let historySession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private static func remote(_ path: String) async throws -> Data {
        guard let cookie = BizMapViewModel.readStatusCookie() else {
            throw ReadError.message("需求流尚未登录，请先更新登录信息。")
        }
        var request = URLRequest(url: URL(string: "https://ai.tmallyc.com/prd/api/requirement/" + path)!)
        request.timeoutInterval = 20
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let (data, response) = try await historySession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ReadError.message("历史需求读取失败，请检查网络与登录信息。")
        }
        return data
    }
}
