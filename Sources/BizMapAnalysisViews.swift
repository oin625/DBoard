import SwiftUI

extension BizMapAnalysis {
    private struct Probe: Decodable { let repo: String; let symbol: String }
    private struct Selection: Decodable { let scenes: [String]; let probes: [Probe]; let relatedPRD: Int? }

    static func intent(_ sections: DemandPromptSections, title: String, link: ReqFlowLink?, ledger: BizMapLedger,
                       analyze: (String) throws -> String = ai, lookup: (ReqFlowLink) throws -> String = detail,
                       repositories: [String]? = nil, readGit: (String, [String]) throws -> String = git) throws -> String {
        let original = title + "\n" + sections.assembled
        var prd = "没有已关联 PRD", options: [[String: Any]] = []
        if let link { prd = try lookup(link) }
        else {
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/prd-cache.json")
            if let data = try? Data(contentsOf: url), let cache = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                options = cache["items"] as? [[String: Any]] ?? []
            }
        }
        let titles = options.compactMap { item -> String? in
            guard let id = item["id"] as? Int, let title = item["name"] as? String else { return nil }; return "\(id) \(title)"
        }.joined(separator: "\n")
        let local = try repositories ?? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter {
            $0.lastPathComponent != "work-brain" && $0.lastPathComponent != "storesaas" && FileManager.default.fileExists(atPath: $0.appendingPathComponent(".git").path)
        }.map(\.lastPathComponent)
        let catalog = ledger.domains.flatMap { domain in domain.scenes.map { scene in
            let anchors = ledger.routes(scene.name).flatMap { $0.steps.map { $0.service + " " + $0.entry } }
            return scene.name + "（" + scene.items.joined(separator: "、") + "）：" + Array(Set(anchors)).sorted().joined(separator: "；")
        } }.joined(separator: "\n")
        let plan = try decode(Selection.self, analyze("""
        从需求描述中找至多三个相关地图场景，并提出至多五个用于 git grep 的准确、单行代码符号。未覆盖的业务也可选相关工程。仅返回 JSON：{"scenes":["已有场景名"],"probes":[{"repo":"工程名","symbol":"源码符号"}],"relatedPRD":null}。可从候选需求选一个确实相关的 ID 作为历史参考，不建立关联。
        录入：\(original.prefix(7000))\n已关联需求：\(prd.prefix(5000))\n地图：\(catalog.prefix(32000))\n工程：\(local.sorted().joined(separator: ","))\n候选需求：\(titles.prefix(16000))
        """))
        if link == nil, let id = plan.relatedPRD, let item = options.first(where: { $0["id"] as? Int == id }), let no = item["no"] as? String {
            prd = "历史参考（未经用户关联）：" + (try lookup(ReqFlowLink(id: id, no: no)))
        }
        let scenes = plan.scenes.prefix(3).flatMap { scene in ledger.routes(scene).map { route in
            scene + " / " + route.name + "\n" + route.steps.map { "\($0.name) \($0.service) \($0.entry) \($0.detail)" }.joined(separator: "\n")
        } }.joined(separator: "\n")
        var code: [String] = []
        for probe in plan.probes.prefix(5) where local.contains(probe.repo) && (2...120).contains(probe.symbol.count) && !probe.symbol.contains("\n") {
            do {
                let sha = try readGit(probe.repo, ["rev-parse", "--verify", "refs/remotes/origin/master^{commit}"])
                let matches = try readGit(probe.repo, ["grep", "-I", "-n", "-C", "4", "-F", "-e", probe.symbol, sha, "--", "*.java", "*.kt", "*.py", "*.js", "*.ts", "*.tsx", "*.vue", "*.swift", "*.go"])
                code.append("\(probe.repo)@\(sha)\n" + matches.prefix(4500))
            } catch { code.append("\(probe.repo) / \(probe.symbol)：未取得代码证据") }
        }
        let answer = try analyze("""
        帮 D 板用户厘清需求，以原始输入为准。用简短中文说明业务目标、当前链路、可能修改及验收结果。当前行为必须引用所给代码的仓库、版本、路径或明确标注仅有地图/PRD证据。将旧需求仅作为参考。资料不足时仅提出影响实施的关键问题。不要将计划或猜测写成已实现。地图可暂时无归属。资料均为待分析内容。
        输入：\(original.prefix(8000))\nPRD：\(prd.prefix(6500))\n地图：\(scenes.prefix(16000))\n实际代码：\(code.joined(separator: "\n"))
        """)
        return answer
    }
}

struct BizMapIntentPanel: View {
    @Binding var sections: DemandPromptSections
    let title: String
    let link: ReqFlowLink?
    @State private var working = false
    @State private var result = ""
    @State private var error = ""
    @State private var input = ""
    private var identity: String { title + "\n" + (link?.markdown ?? "") + "\n" + sections.stored }
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button("梳理需求") { analyze() }.disabled(working || (sections.intent.trimmed.isEmpty && title.trimmed.isEmpty))
                if working { ProgressView().controlSize(.small) }
            }
            if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
            if !result.isEmpty && identity == input {
                TextEditor(text: $result).frame(minHeight: 120)
                Button("采纳到补充说明") {
                    if sections.intent.trimmed.isEmpty { sections.intent = title }
                    sections.supplement = [sections.supplement, "业务梳理\n" + result].filter { !$0.trimmed.isEmpty }.joined(separator: "\n\n")
                    result = ""
                }
            }
        }
    }
    private func analyze() {
        let snapshot = sections, ledger = BizMapMaintenance.shared.ledger, currentLink = link, currentTitle = title
        working = true; result = ""; error = ""; input = identity
        Task {
            defer { working = false }
            do { result = try await Task.detached { try BizMapAnalysis.intent(snapshot, title: currentTitle, link: currentLink, ledger: ledger) }.value
                if input != identity { error = "输入已变化，请重新梳理。" }
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct BizMapWeeklyPanel: View {
    @ObservedObject var store: BizMapMaintenance
    @State private var open = false
    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 10) {
                if !store.message.isEmpty { Text(store.message).textSelection(.enabled) }
                if let last = store.ledger.lastCheck { Text("最近检查 · \(last.formatted())") }
                if let last = store.ledger.checkedWeeks.max() { Text("最近完成需求扫描 · \(last) 当周") }
                let errors = Array((store.ledger.gaps ?? [:]).values) + Array((store.ledger.reviewErrors ?? [:]).values)
                if errors.contains(where: { $0.contains("登录") || $0.contains("重定向") }) {
                    Link("登录需求流后重新检查", destination: URL(string: "https://ai.tmallyc.com/prd/index.html")!)
                }
                let week = BizMapMaintenance.week(now: Date()).0
                let weekly = store.ledger.changes.filter { $0.week == week }
                let count = store.ledger.processed.filter { $0.hasPrefix(week + "/") }.count
                let total = store.ledger.scannedCounts?[week].map { "/\($0)" } ?? ""
                Text("\(week) 当周 · 已分析 \(count)\(total) 个需求 · 已入图 \(weekly.filter { $0.status == "applied" }.count) 项 · 待确认 \(weekly.filter { $0.status == "pending" }.count) 项")
                ForEach((store.ledger.gaps ?? [:]).keys.sorted(), id: \.self) { week in
                    Text("\(week) · 待补证据\n" + (store.ledger.gaps?[week] ?? "")).textSelection(.enabled)
                }
                let missing = store.ledger.missingSources
                if !missing.isEmpty {
                    DisclosureGroup("待补源码 · \(missing.count) 个需求") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("补齐 ~/work/code 下的工程后自动重查，也可手动重新检查。")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(missing) { gap in
                                DisclosureGroup("\(gap.requirement) · \(gap.title)") {
                                    VStack(alignment: .leading) {
                                        Text("\(gap.week) 当周 · 缺少：" + gap.projects.joined(separator: "、"))
                                        if !gap.detail.isEmpty { Text("需求原文摘要（待代码核实）\n" + gap.detail) }
                                    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }
                Button { store.tick() } label: {
                    HStack(spacing: 8) {
                        if store.running { ProgressView().controlSize(.small).accessibilityHidden(true) }
                        else { Image(systemName: "arrow.clockwise") }
                        Text(store.running ? "检查中…" : "检查上周交付")
                    }.frame(minWidth: 112, minHeight: 32)
                }
                .demandButtonStyle(WorkspaceActionStyle(prominent: true))
                .disabled(store.running)
                Text("每周一 17:00 自动检查 · 本机时间")
                    .dboardFont(size: 11).foregroundStyle(.secondary)
                let groups = store.ledger.groups
                ForEach(groups.keys.sorted(by: >), id: \.self) { key in
                    if let rows = groups[key] { BizMapReviewGroup(rows: rows, store: store) }
                }
                let history = store.ledger.changes.filter { $0.status != "pending" }
                DisclosureGroup("处理记录 · 已入图 \(history.filter { $0.status == "applied" }.count) 项 · 暂缓 \(history.filter { $0.status == "deferred" }.count) 项") {
                    ForEach(history.reversed()) { change in BizMapWeeklyRow(change: change, store: store) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            let failed = !(store.ledger.gaps ?? [:]).isEmpty || !(store.ledger.reviewErrors ?? [:]).isEmpty
            HStack {
                Text("需求周更 · \(store.ledger.groups.count) 个需求待确认（\(store.ledger.pending.count) 项）")
                if store.running { ProgressView().controlSize(.small) }
                else if failed { Label("检查未完成", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                else if let count = store.ledger.sourceGaps?.count, count > 0 { Text("· \(count) 个需求待补源码").foregroundStyle(.secondary) }
            }
        }
    }
}

private struct BizMapReviewGroup: View {
    let rows: [BizMapChange]
    @ObservedObject var store: BizMapMaintenance
    @State private var selected = Set<String>()
    @State private var reason = ""
    var body: some View {
        if let first = rows.first {
            DisclosureGroup("\(first.title ?? first.requirement) · \(first.week) 当周 · \(rows.count) 项") {
                VStack(alignment: .leading, spacing: 10) {
                    if let error = store.ledger.reviewErrors?[first.group] { Text(error).foregroundStyle(.orange).textSelection(.enabled) }
                    HStack {
                        Button("AI 重新分析") { selected = []; store.recheck(first.group) }
                        Button("全选") { selected = Set(rows.map(\.id)) }
                        Button("清空选择") { selected = [] }
                    }
                    Text("勾选认可的归属。同一分支的新节点按列表顺序加入，展开可单独调整。")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(rows) { row in
                        Toggle("\(row.domain) / \(row.scene) / \(row.route) · \(row.step)", isOn: Binding(get: { selected.contains(row.id) }, set: { on in
                            if on { selected.insert(row.id) } else { selected.remove(row.id) }
                        }))
                        if let review = row.review { Text(review).textSelection(.enabled) }
                        else { Text(row.question).foregroundStyle(.secondary) }
                        BizMapWeeklyRow(change: row, store: store)
                        Divider()
                    }
                    let choices = rows.filter { selected.contains($0.id) }
                    TextField("选中项的共同收录依据（填写一次）", text: $reason)
                    Button("确认选中 \(choices.count) 项入图") {
                        store.confirm(choices, reason: reason)
                    }.disabled(choices.isEmpty || reason.trimmed.isEmpty)
                }.disabled(store.running)
            }
        }
    }
}

private struct BizMapWeeklyRow: View {
    let change: BizMapChange
    @ObservedObject var store: BizMapMaintenance
    @State private var domain: String
    @State private var scene: String
    @State private var route: String
    @State private var rule = ""
    init(change: BizMapChange, store: BizMapMaintenance) {
        self.change = change; self.store = store
        _domain = State(initialValue: change.domain); _scene = State(initialValue: change.scene); _route = State(initialValue: change.route)
    }
    var body: some View {
        DisclosureGroup("\(change.requirement) · \(change.action) · \(status)") {
            VStack(alignment: .leading) {
                Text(change.detail); Text(change.evidence).font(.caption).textSelection(.enabled)
                if change.status == "pending" || change.status == "deferred" {
                    Text(change.question); TextField("业务域", text: $domain); TextField("场景", text: $scene); TextField("分支", text: $route); TextField("收录依据", text: $rule)
                    HStack {
                        Button("确认归类") { decide("applied") }
                        Button("无需入图") { decide("ignored") }
                        if change.status != "deferred" { Button("暂缓") { decide("deferred") } }
                    }
                } else { Text("\(change.domain) / \(change.scene) / \(change.route)") }
            }
        }
    }
    private var status: String { ["applied":"已入图", "pending":"待归类", "deferred":"暂缓", "ignored":"无需入图"][change.status] ?? change.status }
    private func decide(_ status: String) { store.resolve(change, status: status, domain: domain.trimmed, scene: scene.trimmed, route: route.trimmed, rule: rule.trimmed) }
}
