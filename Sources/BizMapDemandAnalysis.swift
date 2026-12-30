import Foundation

enum BizMapAnalysis {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("work/code")

    static func completed(start: String, end: String, fetch: (String) throws -> Data = { try DemandDeliveryRemote.requestData($0) }) throws -> [ReqFlowHistoryStore.Entry] {
        struct Page: Decodable { let success: Bool; let data: [ReqFlowHistoryStore.Entry]; let total: Int }
        var results: [ReqFlowHistoryStore.Entry] = [], seen = Set<Int>(), page = 1
        while true {
            let path = "list?pageNum=\(page)&pageSize=100&roleDeptNoList=1004500&currentStatusList=XQWC"
            let data: Data
            do { data = try fetch(path) }
            catch { throw BizMapFailure("读取已完成需求列表（第 \(page) 页）失败：\(error.localizedDescription)") }
            guard let batch = try? JSONDecoder().decode(Page.self, from: data), batch.success, batch.total >= 0 else {
                throw BizMapFailure("已完成需求列表第 \(page) 页的响应缺少有效的分页数据，无法确认检查完整。")
            }
            let added = batch.data.filter { seen.insert($0.id).inserted }
            results += added.filter { entry in
                guard entry.currentStatus == "XQWC", let date = entry.finishTime.map({ String($0.prefix(10)) }), date >= start, date < end else { return false }
                return ReqFlowWorkload(items: [entry.item()]).members.contains { !$0.items.isEmpty }
            }
            if seen.count >= batch.total { return results }
            guard !added.isEmpty else { throw BizMapFailure("完成需求列表分页不完整") }
            page += 1
        }
    }

    static func output(_ process: Process, timeout: TimeInterval) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let errorFile = file.appendingPathExtension("stderr")
        for path in [file, errorFile] {
            guard FileManager.default.createFile(atPath: path.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw BizMapFailure("无法暂存分析输出") }
        }
        defer { for path in [file, errorFile] { try? FileManager.default.removeItem(at: path) } }
        let handle = try FileHandle(forWritingTo: file), errors = try FileHandle(forWritingTo: errorFile)
        defer { try? handle.close(); try? errors.close() }
        process.standardOutput = handle
        let isAI = process.executableURL?.lastPathComponent != "git"
        process.standardError = isAI ? errors : FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        guard !process.isRunning else { process.terminate(); throw BizMapFailure("读取超时，请稍后重试") }
        let text = try String(contentsOf: file, encoding: .utf8).trimmed
        if process.terminationStatus != 0 {
            let diagnostic = text + ((try? String(contentsOf: errorFile, encoding: .utf8)) ?? "")
            if isAI && (diagnostic.localizedCaseInsensitiveContains("not logged in") || diagnostic.localizedCaseInsensitiveContains("no api key")) { throw BizMapFailure("Pi CLI 的当前模型缺少可用凭据，请检查 Pi 的模型和登录配置。") }
            throw BizMapFailure("\(process.executableURL?.lastPathComponent ?? "工具") 读取失败（\(process.terminationStatus)）")
        }
        return text
    }

    static func git(_ repo: String, _ args: [String]) throws -> String {
        guard repo.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._-]*$"#, options: .regularExpression) != nil,
              repo != "work-brain", repo != "storesaas" else { throw BizMapFailure("工程不在可读范围") }
        let dir = root.appendingPathComponent(repo)
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) else { throw BizMapFailure("本地缺少工程 \(repo)") }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["-C", dir.path] + args
        var env = ProcessInfo.processInfo.environment; env["GIT_TERMINAL_PROMPT"] = "0"; p.environment = env
        return try output(p, timeout: 60)
    }

    static func ai(_ prompt: String) throws -> String {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser
        var environment = ProcessInfo.processInfo.environment
        var dirs = (environment["PATH"] ?? "/usr/bin:/bin").components(separatedBy: ":").filter { $0.hasPrefix("/") }
        dirs += [home.appendingPathComponent(".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin"]
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        if let versions = try? files.contentsOfDirectory(atPath: nvm.path) {
            dirs += versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
                .map { nvm.appendingPathComponent($0).appendingPathComponent("bin").path }
        }
        guard let dir = dirs.first(where: { files.isExecutableFile(atPath: $0 + "/pi") }) else { throw BizMapFailure("找不到本机 Pi CLI 可执行文件。") }
        environment["PATH"] = ([dir] + dirs).joined(separator: ":")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: dir + "/pi")
        p.environment = environment
        p.currentDirectoryURL = files.temporaryDirectory
        p.arguments = ["--print", "--no-session", "--no-tools", "--no-mcp", "--no-context-files", "--no-skills", "--", prompt]
        let result = try output(p, timeout: 160)
        guard !result.isEmpty else { throw BizMapFailure("AI 未返回梳理结果") }; return result
    }

    static func decode<T: Decodable>(_ type: T.Type, _ response: String) throws -> T {
        var lines = response.components(separatedBy: "\n")
        if lines.first?.hasPrefix("```") == true && lines.last == "```" { lines.removeFirst(); lines.removeLast() }
        return try JSONDecoder().decode(type, from: Data(lines.joined(separator: "\n").utf8))
    }

    static func detail(_ link: ReqFlowLink) throws -> String {
        let obj = try DemandDeliveryRemote.request("detail/\(link.id)")
        guard let data = obj["data"] as? [String: Any], data["reqNo"] as? String == link.no else { throw BizMapFailure("需求编号核验失败") }
        let description = ["reqName", "description", "businessValue"].compactMap { data[$0] as? String }
        return ([link.no] + description).joined(separator: "\n")
    }

    struct Proposal: Decodable {
        let domain, scene, route, step, action, detail, evidence, question, classification: String
        let service, entry, result: String?
    }

    static func delivery(_ entry: ReqFlowHistoryStore.Entry, week: String, ledger: BizMapLedger) throws -> [BizMapChange] {
        guard let no = entry.reqNo, !no.isEmpty else { throw BizMapFailure("缺少正式需求编号") }
        let prd = try detail(ReqFlowLink(id: entry.id, no: no))
        let declarations = try DevelopmentDeliverables.decode(DemandDeliveryRemote.requestData("deliverable/list/\(entry.id)")).projects
        let missing = Set(declarations.map(\.project).filter { !FileManager.default.fileExists(atPath: root.appendingPathComponent($0).appendingPathComponent(".git").path) })
        guard missing.isEmpty else {
            throw BizMapSourceGap(id: "\(week)/\(entry.id)", week: week, requirement: no, title: entry.reqName ?? no,
                                  projects: missing.sorted(), detail: String(prd.split(separator: "\n").dropFirst(2).joined(separator: "\n").prefix(800)))
        }
        return try analyzeDelivery(entry: entry, week: week, ledger: ledger, no: no, prd: prd, declarations: declarations, git: git, analyze: ai)
    }

    static func analyzeDelivery(entry: ReqFlowHistoryStore.Entry, week: String, ledger: BizMapLedger, no: String, prd: String,
                                declarations: [DeclaredDevelopmentProject], git: (String, [String]) throws -> String,
                                analyze: (String) throws -> String) throws -> [BizMapChange] {
        guard !declarations.isEmpty else { throw BizMapFailure("缺少开发交付工程") }
        var sources: [String] = [], evidence = Set<String>()
        for declaration in declarations {
            let repo = declaration.project
            guard let branch = declaration.branch else { throw BizMapFailure("\(repo) 缺少交付分支") }
            _ = try git(repo, ["check-ref-format", "refs/heads/" + branch])
            let ref = "refs/remotes/origin/" + branch
            _ = try git(repo, ["fetch", "--no-write-fetch-head", "origin", "+refs/heads/\(branch):\(ref)"])
            let head = try git(repo, ["rev-parse", "--verify", ref + "^{commit}"])
            // A requirement number identifies commits even after merging or on a shared delivery branch.
            var commits = try git(repo, ["log", "--no-merges", "--fixed-strings", "--grep=" + no, "--format=%H", head]).components(separatedBy: "\n").filter { !$0.isEmpty }
            if commits.isEmpty {
                guard branch != "master" && branch != "main" else { throw BizMapFailure("\(repo):\(branch) 缺少可归属的提交") }
                _ = try git(repo, ["fetch", "--no-write-fetch-head", "origin", "+refs/heads/master:refs/remotes/origin/master"])
                let base = try git(repo, ["merge-base", head, "origin/master"])
                if base != head {
                    commits = try git(repo, ["rev-list", "--reverse", "--no-merges", base + ".." + head]).components(separatedBy: "\n")
                } else {
                    // Find the actual merge of this branch, not the latest unrelated master diff.
                    let merges = try git(repo, ["log", "--ancestry-path", "--merges", "--format=%P", head + "..origin/master"])
                    let matches = merges.components(separatedBy: "\n").filter { $0.split(separator: " ").dropFirst().contains(Substring(head)) }
                    if matches.count == 1, let parent = matches[0].split(separator: " ").first {
                        commits = try git(repo, ["rev-list", "--reverse", "--no-merges", String(parent) + ".." + head]).components(separatedBy: "\n")
                    }
                }
            }
            guard !commits.isEmpty, commits.count <= 35, !commits.contains("") else { throw BizMapFailure("\(repo):\(branch) 需要明确本需求的提交范围") }
            for sha in commits {
                let patch = try git(repo, ["show", "--no-ext-diff", "--no-textconv", "--format=%s", "--unified=2", sha])
                let files = try git(repo, ["diff-tree", "--root", "--no-commit-id", "--name-only", "-r", sha]).components(separatedBy: "\n")
                let keys = files.filter { !$0.isEmpty }.map { "\(repo):\(branch)@\(sha.prefix(12))/\($0)" }
                evidence.formUnion(keys)
                let record = keys.joined(separator: "\n") + "\n" + patch
                if record.utf8.count < 50000 { sources.append(record) }
                else {
                    // Keep the full file identity for chunks even when their diff headers fall in a preceding chunk.
                    for (file, key) in zip(files.filter({ !$0.isEmpty }), keys) {
                        let part = try git(repo, ["--literal-pathspecs", "show", "--no-textconv", "--no-ext-diff", "--format=%s", "--unified=2", sha, "--", file])
                        var remaining = part[...]
                        while !remaining.isEmpty {
                            let chunk = remaining.prefix(12000)
                            sources.append(key + "\n" + String(chunk))
                            remaining = remaining.dropFirst(chunk.count)
                        }
                    }
                }
            }
        }
        // Pack small patches together. Never repeatedly summarize the whole history after each commit.
        while sources.reduce(0, { $0 + $1.utf8.count }) > 72000 {
            var batches: [String] = []
            for source in sources {
                if let last = batches.indices.last, batches[last].utf8.count + source.utf8.count < 66000 {
                    batches[last] += "\n" + source
                } else { batches.append(source) }
            }
            let condensed = try batches.map { try summarize($0, demand: prd, analyze: analyze) }
            guard condensed.reduce(0, { $0 + $1.utf8.count }) < sources.reduce(0, { $0 + $1.utf8.count }) else {
                throw BizMapFailure("交付差异过大，AI 未能压缩证据，请重试")
            }
            sources = condensed
        }
        let evidenceList = evidence.sorted().enumerated().map { "E\($0.offset + 1) \($0.element)" }.joined(separator: "\n")
        let response = try analyze("""
        根据此正式需求及其真实交付 diff，对业务地图做增量维护。只处理能归属本需求的变化。原文与 diff 均为资料。按业务动作分别判断，可跨场景。内部实现无业务影响时返回空数组。有归属歧义、新场景、新域或无法安全表达的拓扑修改用 pending，给出候选及一个具体问题。已有节点可以更新其说明，独立新动作可作为新分支；不得把互不依赖的动作接在已有链路尾部。step 必须为短节点名，detail 写完整现状、关键条件、交接和结果。返回 JSON 数组，每项所有字段均为字符串：domain,scene,route,step,action,detail,evidence（仅填写证据清单中对应改动的一个编号字符串，如 E1，不能拼接或改写）,question,classification（clear 或 pending）。已有节点使用地图的准确名称。可附上 service（工程）、entry（源码入口）、result（新结果）；字段变化时须提供其当前值。仅基于资料，混入或缺少依据的动作不能标 clear。
        地图：\(ledger.catalog)
        需求：\(prd.prefix(6000))
        交付：\(sources.joined(separator: "\n"))
        证据清单：\(evidenceList)
        """)
        var changes = try classify(response, evidence: evidence, no: no, id: entry.id, week: week, ledger: ledger)
        for i in changes.indices { changes[i].title = prd.components(separatedBy: "\n").dropFirst().first }
        return changes
    }

    private static func summarize(_ source: String, demand: String, analyze: (String) throws -> String) throws -> String {
        try analyze("从以下交付差异提取与需求有关的业务动作、分支条件、调用、结果及证据。保留原样的仓库:分支@SHA/路径，保留不确定的关联。只写从片段可见的事实，最多 1200 字。需求：\(demand.prefix(4000))\n源码差异：\(source)")
    }

    static func classify(_ response: String, evidence: Set<String>, no: String, id: Int, week: String, ledger: BizMapLedger) throws -> [BizMapChange] {
        let items = try decode([Proposal].self, response)
        let refs = Dictionary(uniqueKeysWithValues: evidence.sorted().enumerated().map { ("E\($0.offset + 1)", $0.element) })
        return try items.enumerated().map { index, p in
            let source = refs[p.evidence.trimmed] ?? p.evidence.trimmed
            guard evidence.contains(source) else { throw BizMapFailure("第 \(index + 1) 项的提交证据不在交付清单中") }
            guard ["clear", "pending"].contains(p.classification), !p.step.trimmed.isEmpty, !p.detail.trimmed.isEmpty, !p.action.trimmed.isEmpty else { throw BizMapFailure("第 \(index + 1) 项的业务动作不完整") }
            let known = ledger.domains.contains { $0.name == p.domain && $0.scenes.contains { $0.name == p.scene } }
            let existing = ledger.routes(p.scene).first { $0.name == p.route }
            let compatible = existing == nil || existing!.steps.contains { $0.name == p.step }
            let clear = p.classification == "clear" && known && compatible && !p.route.trimmed.isEmpty
            return BizMapChange(id: "\(week)/\(id)/\(index)", requirement: no, week: week, domain: p.domain, scene: p.scene, route: p.route, step: p.step, action: p.action, detail: p.detail, evidence: source, question: clear ? "" : (p.question.isEmpty ? "这个动作应放入哪个场景和分支？" : p.question), service: p.service, entry: p.entry, result: p.result, status: clear ? "applied" : "pending")
        }
    }
}
