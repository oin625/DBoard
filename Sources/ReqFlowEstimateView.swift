import SwiftUI

struct ReqFlowEstimateView: View {
    let revision: String?
    @ObservedObject private var history = ReqFlowSync.shared
    @AppStorage("reqFlow.optDeliveries") private var optDeliveries = ""
    @State private var person = ""
    @EnvironmentObject private var fm: FontManager
    @EnvironmentObject private var theme: ThemeManager
    private let size = 10
    @State private var page = 0

    struct PendingItem: Identifiable {
        let entry: ReqFlowHistoryStore.Entry
        let row: ReqFlowHistoryStore.Delivery
        let author: String
        var id: Int { row.id ?? entry.id }
        var estimate: ReqFlowPendingEstimate?
        var includeOPT = false
        var points: Int? { estimate?.points.map { $0 + (includeOPT ? 10 : 0) } }
    }

    static func pendingItems(catalog: ReqFlowLocal.Catalog?, scores: [Int: ReqFlowLocal.Scores],
                             estimates: [Int: ReqFlowPendingEstimate], optIDs: Set<Int> = []) -> [PendingItem] {
        var items = [PendingItem]()
        for entry in catalog?.entries ?? [] {
            for row in scores[entry.id]?.rows ?? [] where row.score == nil {
                let author = ReqFlowWorkload.personName(row.authorName)
                guard !author.isEmpty else { continue }
                let estimate = row.id.flatMap { estimates[$0] }
                items.append(PendingItem(entry: entry, row: row, author: author, estimate: estimate, includeOPT: row.id.map(optIDs.contains) ?? false))
            }
        }
        return items.sorted {
            let lhs = $0.points ?? -1
            let rhs = $1.points ?? -1
            if lhs != rhs { return lhs > rhs }
            return ($0.entry.finishTime ?? "") > ($1.entry.finishTime ?? "")
        }
    }

    struct PersonTotal: Identifiable {
        let name: String
        let points: Int?
        let partial: Bool
        let count: Int
        var id: String { name }
    }

    static func personTotals(_ items: [PendingItem]) -> [PersonTotal] {
        Dictionary(grouping: items, by: \.author).map { name, rows in
            let known = rows.compactMap(\.points)
            return PersonTotal(name: name,
                               points: known.isEmpty ? nil : known.reduce(0, +),
                               partial: rows.contains { ($0.estimate?.missingRepos ?? 0) > 0 },
                               count: rows.count)
        }.sorted {
            let lhs = $0.points ?? -1
            let rhs = $1.points ?? -1
            if lhs != rhs { return lhs > rhs }
            return $0.name < $1.name
        }
    }

    var body: some View {
        let optIDs = Set(optDeliveries.split(separator: ",").compactMap { Int($0) })
        let all = Self.pendingItems(catalog: history.catalog, scores: history.scores, estimates: history.pendingEstimates, optIDs: optIDs)
        let legacyEntries = Self.legacyEntries(catalog: history.catalog, scores: history.scores)
        let items = person.isEmpty ? all : all.filter { $0.author == person }
        let visible = Array(items.dropFirst(page * size).prefix(size))
        let totals = Self.personTotals(all)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(person.isEmpty ? "即将得分 · 点击姓名只看该人" : "只看 \(person) · 再次点击取消")
                    .fontWeight(.semibold)
                Spacer()
                Button("刷新") { history.start(revision, force: true) }.disabled(history.busy)
                    .help("重新核对已完成需求与交付物评分")
            }
            Text(history.message + (history.estimating ? " · 正在估算待评交付物…" : ""))
                .foregroundStyle(theme.current.textSecondary)
            if !legacyEntries.isEmpty {
                Text("待评记录为旧版缓存，正在重新读取工程分支…")
                    .foregroundStyle(.orange)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(totals) { total in
                    personCard(total)
                }
            }
            if history.catalog != nil && items.isEmpty {
                Text("当前没有待评交付物：开发完成及之后的需求，交付物都已出分或尚未上传。").foregroundStyle(theme.current.textSecondary)
            }
            if !items.isEmpty {
                HStack {
                    Text("待评明细 · 预估分从高到低").fontWeight(.semibold)
                    Spacer()
                    if items.count > size {
                        Button("上一页") { page -= 1 }.disabled(page == 0)
                        Text("\(page + 1) / \((items.count + size - 1) / size)")
                        Button("下一页") { page += 1 }.disabled((page + 1) * size >= items.count)
                    }
                }
                ForEach(visible) { item in
                    Divider()
                    EstimateRow(item: item) { enabled in
                        var ids = optIDs
                        if enabled { ids.insert(item.id) } else { ids.remove(item.id) }
                        optDeliveries = ids.sorted().map(String.init).joined(separator: ",")
                    }
                }
            }
            Text("按交付分支估算本人新增行，排除 Audi、文档和二进制文件。跨语言按前后端较少一侧估算。勾选 OPT 在本机加 10 分，出分后以平台为准。")
                .foregroundStyle(theme.current.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(fm.font(12))
        .onChange(of: person) { page = 0 }
        .onChange(of: totals.map(\.name)) {
            if !person.isEmpty && !totals.contains(where: { $0.name == person }) { person = "" }
        }
        .onChange(of: items.count) { page = min(page, max(0, items.count - 1) / size) }
        .task(id: revision) {
            while !Task.isCancelled {
                history.start(revision)
                do { try await Task.sleep(for: .seconds(3600)) } catch { break }
            }
        }
        .task(id: legacyEntries.map(\.id)) {
            for entry in legacyEntries {
                while history.busy {
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                }
                await history.refresh(entry)
            }
            if !legacyEntries.isEmpty { history.estimatePending(history.catalog?.entries ?? []) }
        }
    }

    static func legacyEntries(catalog: ReqFlowLocal.Catalog?, scores: [Int: ReqFlowLocal.Scores]) -> [ReqFlowHistoryStore.Entry] {
        (catalog?.entries ?? []).filter { entry in
            scores[entry.id]?.rows.contains { $0.score == nil && $0.estimateFieldsLoaded != true } ?? false
        }
    }

    private func personCard(_ total: PersonTotal) -> some View {
        let selected = person == total.name
        return Button {
            person = selected ? "" : total.name
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(total.name).fontWeight(.semibold)
                Text(total.points.map { total.partial ? "即将 +≥\($0) 分" : "即将 +\($0) 分" } ?? "估算中…")
                    .font(fm.font(17).bold()).monospacedDigit()
                    .foregroundStyle(total.points != nil ? theme.current.accentPrimary : theme.current.textSecondary)
                Text("\(total.count) 份待评").foregroundStyle(theme.current.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(theme.current.accentPrimary.opacity(selected ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.current.accentPrimary.opacity(selected ? 0.55 : 0), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .demandButtonStyle(.plain)
        .help(selected ? "取消筛选，显示全部人员" : "只看 \(total.name) 的待评交付物")
    }
}

struct EstimateRow: View {
    let item: ReqFlowEstimateView.PendingItem
    var setOPT: (Bool) -> Void = { _ in }
    @EnvironmentObject private var theme: ThemeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                if let url = URL(string: item.entry.item().url) {
                    Link("\(item.entry.reqNo ?? "")  \(item.entry.reqName ?? "需求详情") ↗", destination: url).fontWeight(.medium)
                }
                Text(item.author).foregroundStyle(theme.current.textSecondary)
                if item.entry.currentStatus != "XQWC" {
                    Text(item.entry.currentStatusName ?? "开发完成")
                        .foregroundStyle(theme.current.accentPrimary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(theme.current.accentPrimary.opacity(0.10), in: Capsule())
                }
                Spacer()
                Text(item.entry.finishTime.map { String($0.prefix(10)) } ?? "未完结").foregroundStyle(theme.current.textSecondary)
                scoreBadge
            }
            if let estimate = item.estimate {
                ForEach(estimate.repositories.indices, id: \.self) { index in
                    let repo = estimate.repositories[index]
                    Text(repoLine(repo)).foregroundStyle(theme.current.textSecondary)
                }
                if let reason = estimate.failureReason {
                    Text("平台失败原因：\(reason)").foregroundStyle(.orange)
                }
                if case .ready(_, let code, let multi, let lines, _) = estimate.status {
                    HStack {
                        Text("本人新增 \(lines) 行 · 代码量 \(code) · 多库 \(multi) · 跨语言 \(estimate.crossLanguagePoints)")
                            .foregroundStyle(theme.current.textSecondary)
                        Toggle("OPT +10", isOn: Binding(get: { item.includeOPT }, set: setOPT))
                            .toggleStyle(.checkbox)
                            .help("独立完成开发和测试时勾选，仅用于此交付物的本机预估")
                    }
                }
                if estimate.scoringInFlight {
                    Text("平台正在评分，出分后自动替换为正式分").foregroundStyle(theme.current.textSecondary)
                }
                if estimate.missingRepos > 0 {
                    Text("另有 \(estimate.missingRepos) 个仓库本机未取到，预估为下限").foregroundStyle(.orange)
                }
            } else {
                Text("等待本机估算…").foregroundStyle(theme.current.textSecondary)
            }
        }
        .padding(.vertical, 3)
    }

    private var scoreBadge: some View {
        let text: String
        if let points = item.points {
            let partial = (item.estimate?.missingRepos ?? 0) > 0
            text = partial ? "预估 ≥\(points) 分" : "预估 \(points) 分"
        } else {
            text = item.estimate?.status.label ?? "待估算"
        }
        return Text(text)
            .font(.system(size: 13, weight: .semibold)).monospacedDigit()
            .foregroundStyle(item.points != nil ? theme.current.accentPrimary : Color.orange)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background((item.points != nil ? theme.current.accentPrimary : Color.orange).opacity(0.12), in: Capsule())
    }

    private func repoLine(_ repo: ReqFlowPendingEstimate.Repository) -> String {
        if !repo.counted { return "\(repo.name):\(repo.branch) · 排除不计分" }
        if let lines = repo.lines { return "\(repo.name):\(repo.branch) · 本人新增 \(lines) 行" }
        if repo.fetched { return "\(repo.name):\(repo.branch) · 分支或基点无法核对" }
        let missing = ReqFlowPendingGit.repositoryDirectory(repo.name) == nil
        return "\(repo.name):\(repo.branch) · " + (missing ? "本机没有该仓库，克隆到 ~/work/code 后可估算" : "本机未取到行数")
    }
}
