import SwiftUI

extension ReqFlowHistoryStore.Entry {
    var lead: String { ReqFlowWorkload.personName(devLeadName) }
    var developers: Set<String> {
        let team = (devTeam ?? "").components(separatedBy: CharacterSet(charactersIn: ",，、;；"))
        return Set(team.map { ReqFlowWorkload.personName($0) } + [lead]).subtracting([""])
    }
    var month: String { String((finishTime ?? "").prefix(7)) }
    func matches(_ person: String, leadOnly: Bool, month: String) -> Bool {
        (person.isEmpty || (leadOnly ? lead == person : developers.contains(person))) && (month.isEmpty || self.month == month)
    }
}

struct ReqFlowCompletedView: View {
    let revision: String?
    @State var person: String
    @ObservedObject private var history = ReqFlowSync.shared
    @State private var month = ""
    @State private var leadOnly = false
    @State private var page = 0
    @State private var byScore = true
    @EnvironmentObject private var fm: FontManager
    @EnvironmentObject private var theme: ThemeManager
    private let size = 8

    var body: some View {
        let entries = (history.catalog?.entries ?? []).filter { $0.currentStatus == "XQWC" }
        let report = ReqFlowScoreReport(entries: entries, scores: history.scores, person: person, leadOnly: leadOnly, period: month)
        let filtered = byScore && !person.isEmpty ? report.rankedEntries : report.filtered
        let visible = Array(filtered.dropFirst(page * size).prefix(size))
        let people = report.people.union([person]).subtracting([""]).sorted()
        let months = report.periods
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("开发人员", selection: $person) {
                    Text("全部开发人员").tag("")
                    ForEach(people, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(maxWidth: 160)
                Toggle("仅负责人", isOn: $leadOnly).disabled(person.isEmpty)
                Picker("完成时间", selection: $month) {
                    Text("全部时间").tag("")
                    ForEach(months, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(maxWidth: 130)
                Spacer()
                Button("刷新") { history.start(revision, force: true) }.disabled(history.busy)
                    .help("核对历史列表，补齐缺失和到期的交付物")
            }
            Text(history.message).foregroundStyle(theme.current.textSecondary)
            if history.catalog != nil {
                ReqFlowScorePanel(report: report, person: $person, period: $month)
            }
            if history.catalog != nil && filtered.isEmpty { Text("该条件下没有已完成需求") }
            if !filtered.isEmpty {
                HStack {
                    Text("已完成 \(filtered.count) 项").fontWeight(.semibold)
                    if !person.isEmpty {
                        Picker("需求排序", selection: $byScore) {
                            Text("个人得分 ↓").tag(true)
                            Text("完成时间 ↓").tag(false)
                        }.labelsHidden().frame(maxWidth: 130).onChange(of: byScore) { page = 0 }
                    } else { Text("完成时间 ↓") }
                    Spacer()
                    Button("上一页") { page -= 1 }.disabled(page == 0)
                    Text("\(page + 1) / \((filtered.count + size - 1) / size)")
                    Button("下一页") { page += 1 }.disabled((page + 1) * size >= filtered.count)
                }
                Text("开发交付物复杂度 · 展示需求下所有提交人的逐份评分").foregroundStyle(theme.current.textSecondary)
                ForEach(visible, id: \.id) { entry in
                    Divider()
                    CompletedRow(entry: entry, person: person, history: history)
                }
            }
        }
        .font(fm.font(12))
        .onChange(of: person) { page = 0 }
        .onChange(of: month) { page = 0 }
        .onChange(of: leadOnly) { page = 0 }
        .onChange(of: filtered.count) { page = min(page, max(0, filtered.count - 1) / size) }
        .onChange(of: months) { if !months.contains(month) { month = "" } }
        .onChange(of: visible.map(\.id), initial: true) { history.prioritize(visible.map(\.id)) }
        .task(id: revision) {
            while !Task.isCancelled {
                history.start(revision)
                do { try await Task.sleep(for: .seconds(3600)) } catch { break }
            }
        }
    }
}

private struct CompletedRow: View {
    let entry: ReqFlowHistoryStore.Entry
    let person: String
    @ObservedObject var history: ReqFlowSync
    @EnvironmentObject private var theme: ThemeManager

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top) {
                if let url = URL(string: entry.item().url) {
                    Link("\(entry.reqNo ?? "")  \(entry.reqName ?? "需求详情") ↗", destination: url).fontWeight(.medium)
                }
                Spacer()
                Text(String((entry.finishTime ?? "完成日期未知").prefix(10))).foregroundStyle(theme.current.textSecondary)
                Button { Task { await history.refresh(entry) } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(history.busy).help("立即重新读取该需求的交付物评分")
            }
            Text("负责人：\(entry.lead.isEmpty ? "未登记" : entry.lead)" + (!person.isEmpty && person != entry.lead ? " · \(person) 参与开发" : ""))
                .foregroundStyle(theme.current.textSecondary)
            if history.failed.contains(entry.id) { Text("读取失败 · 可重试").foregroundStyle(.orange) }
            if let snapshot = history.scores[entry.id] {
                let rows = snapshot.rows
                if rows.isEmpty { Text("暂无开发交付物") }
                ForEach(rows.indices, id: \.self) { i in
                    let row = rows[i]
                    let selected = !person.isEmpty && person == ReqFlowWorkload.personName(row.authorName)
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").opacity(selected ? 1 : 0).foregroundStyle(theme.current.accentPrimary)
                        Text(row.authorName ?? "未知提交人").fontWeight(selected ? .bold : .regular).frame(minWidth: 76, alignment: .leading)
                        Text(String((row.createTime ?? "").prefix(16))).foregroundStyle(theme.current.textSecondary)
                        Spacer()
                        Text(row.score.map { "\($0) 分" } ?? "待评估")
                            .font(.system(size: selected ? 16 : 13, weight: selected ? .heavy : .medium)).monospacedDigit()
                            .foregroundStyle(row.score == nil ? Color.orange : theme.current.textPrimary)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(theme.current.accentPrimary.opacity(selected ? 0.22 : 0), in: Capsule())
                    }
                    .padding(.horizontal, 8).frame(minHeight: 34)
                    .background(theme.current.accentPrimary.opacity(selected ? 0.13 : 0))
                    .overlay(alignment: .leading) { if selected { Rectangle().fill(theme.current.accentPrimary).frame(width: 3) } }
                    .overlay(alignment: .bottom) { Rectangle().fill(theme.current.textSecondary.opacity(0.3)).frame(height: 1) }
                    .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? .isSelected : [])
                }
            } else if !history.failed.contains(entry.id) { Text(history.busy ? "等待读取交付物…" : "本机暂无记录") }
        }
    }
}
