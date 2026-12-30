import SwiftUI

struct ReqFlowScoreReport {
    typealias Entry = ReqFlowHistoryStore.Entry
    struct Item: Identifiable {
        let entry: Entry
        let points: Double
        var id: Int { entry.id }
    }
    struct Summary {
        var items = [Item]()
        var pending = 0
        var total: Double { items.reduce(0) { $0 + $1.points } }
        var average: Double? { items.isEmpty ? nil : total / Double(items.count) }
        var highest: Item? { items.max { $0.points < $1.points } }
        var lowest: Item? { items.min { $0.points < $1.points } }
        var label: String { items.isEmpty ? "—" : total.formatted() + " 分" }
    }
    static let team = ReqFlowWorkload.carOwnerRoster.map(\.name).filter { !ReqFlowWorkload.nonCarOwnerMembers.contains($0) }
    var rankedTeam: [String] {
        let totals = members.compactMapValues { $0.items.isEmpty ? nil : $0.total }
        return Self.team.sorted { (totals[$0] ?? -.infinity) > (totals[$1] ?? -.infinity) }
    }
    var personalPoints = [Int: Double]()
    var rankedEntries: [Entry] {
        filtered.sorted { (personalPoints[$0.id] ?? -.infinity) > (personalPoints[$1.id] ?? -.infinity) }
    }
    var filtered = [Entry]()
    var people = Set(team)
    var members = [String: Summary]()
    var months = [String: Double]()
    var missing = 0
    var periods = [String]()

    static func half(_ month: String) -> String {
        String(month.prefix(4)) + (month.suffix(2) <= "06" ? " 上半年" : " 下半年")
    }

    init(entries: [Entry], scores: [Int: ReqFlowLocal.Scores], person: String, leadOnly: Bool, period: String) {
        var options = Set<String>()
        for entry in entries {
            let date = entry.month
            let year = String(date.prefix(4))
            if date.count == 7 { options.formUnion([date, year, Self.half(date)]) }
            let rows = scores[entry.id]?.rows
            var sums = [String: Double]()
            var pending = [String: Int]()
            for row in rows ?? [] {
                let author = ReqFlowWorkload.personName(row.authorName)
                guard !author.isEmpty else { continue }
                if let raw = row.score, let value = Double(raw), value.isFinite {
                    sums[author, default: 0] += value
                } else { pending[author, default: 0] += 1 }
            }
            let related = entry.developers.union(sums.keys).union(pending.keys)
            people.formUnion(related)
            guard period.isEmpty || period == date || period == year || period == Self.half(date) else { continue }
            if !person.isEmpty && (leadOnly ? entry.lead != person : !related.contains(person)) { continue }
            filtered.append(entry)
            personalPoints[entry.id] = sums[person]
            if rows == nil { missing += 1 }
            for (author, count) in pending { members[author, default: Summary()].pending += count }
            for (author, points) in sums {
                members[author, default: Summary()].items.append(Item(entry: entry, points: points))
                if author == person { months[date.isEmpty ? "日期未知" : date, default: 0] += points }
            }
        }
        periods = options.sorted(by: >)
    }
}

struct ReqFlowScorePanel: View {
    let report: ReqFlowScoreReport
    @Binding var person: String
    @Binding var period: String
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var fm: FontManager
    private var accent: Color { theme.current.accentPrimary }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if person.isEmpty {
                Text("车主组 · 个人交付总分 ↓").font(fm.font(14).bold()).help("按总分从高到低，未评分置后")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], spacing: 8) {
                    ForEach(report.rankedTeam, id: \.self) { name in
                        let stats = report.members[name] ?? .init()
                        Button { person = name } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(name).fontWeight(.medium)
                                    Spacer()
                                    Text(stats.label).bold().foregroundStyle(accent)
                                }
                                Text("已评分 \(stats.items.count) 项 · 待评 \(stats.pending) 份").foregroundStyle(theme.current.textSecondary)
                            }.padding(9).background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).help("查看\(name)的月度总分与需求明细")
                    }
                }
            } else {
                let stats = report.members[person] ?? .init()
                HStack {
                    Text("\(person) · 交付统计").font(fm.font(14).bold()).foregroundStyle(accent)
                    Spacer()
                    Button("返回车主组") { person = "" }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112))], alignment: .leading) {
                    metric("总分", stats.label)
                    metric("需求平均分", stats.average.map { String(format: "%.2f", $0) } ?? "—")
                    metric("已计分需求", "\(stats.items.count) 项")
                    metric("待评交付物", "\(stats.pending) 份")
                }
                if report.months.count > 1 {
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack {
                            ForEach(report.months.keys.sorted(by: >), id: \.self) { key in
                                Button("\(key)  \(report.months[key, default: 0].formatted()) 分") { period = key }
                                    .disabled(key == "日期未知")
                            }
                        }.padding(.bottom, 4)
                    }
                }
                if let high = stats.highest, let low = stats.lowest {
                    extreme("最高分", high)
                    extreme("最低分", low)
                }
            }
            Text("按需求完成时间统计 · 仅计本人已出分的交付物，同一需求先合计再求平均。" + (report.missing > 0 ? " 另有 \(report.missing) 项未读取。" : ""))
                .foregroundStyle(theme.current.textSecondary).fixedSize(horizontal: false, vertical: true)
        }.padding(12).background(theme.current.textPrimary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }
    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(theme.current.textSecondary)
            Text(value).font(fm.font(17).bold()).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func extreme(_ title: String, _ item: ReqFlowScoreReport.Item) -> some View {
        HStack {
            Text(title).foregroundStyle(theme.current.textSecondary)
            Text("\(item.points.formatted()) 分").bold().frame(minWidth: 54, alignment: .trailing)
            if let url = URL(string: item.entry.item().url) {
                Link("\(item.entry.reqNo ?? "")  \(item.entry.reqName ?? "需求详情") ↗", destination: url).multilineTextAlignment(.leading)
            }
        }
    }
}
