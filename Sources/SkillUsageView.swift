import SwiftUI

struct SkillUsageBadges: View {
    let item: SkillItem
    var agent: String? = nil
    @EnvironmentObject private var vm: SkillsViewModel
    @EnvironmentObject private var theme: ThemeManager
    private var agents: [String] { agent.map { [$0] } ?? SkillUsageSnapshot.order }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { ForEach(agents, id: \.self) { badge($0) } }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(agents, id: \.self) { badge($0) }
            }
        }
    }

    private func badge(_ name: String) -> some View {
        let source = vm.usageSnapshot.agent(name)
        let count = source.count(for: item)
        let reads = source.mode.hasPrefix("reads")
        let label = name == "Qoder CN" ? "Qoder" : (name == "OpenCodeCLI" ? "OpenCode" : (name == "CloudCLI" ? "Cloud" : name))
        let value = count.map { String(reads ? $0.reads : $0.calls) } ?? "—"
        return Text(label + (reads ? " 读 " : " ") + value)
            .dboardFont(size: 10).monospacedDigit()
            .foregroundStyle(theme.current.textSecondary)
            .help(name + " · " + (reads ? "技能说明读取记录" : "原生技能调用记录")
                  + (source.mode == "reads-partial" ? "（覆盖不完整）" : "")
                  + (source.error.map { " · " + $0 } ?? "")
                  + (!source.complete ? " · 后台索引中" : ""))
    }
}

struct SkillUsageDetail: View {
    let item: SkillItem
    @EnvironmentObject private var vm: SkillsViewModel
    @EnvironmentObject private var theme: ThemeManager
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("使用记录").dboardFont(size: 11, weight: .medium).foregroundStyle(theme.current.textSecondary)
            ForEach(SkillUsageSnapshot.order, id: \.self) { name in
                let source = vm.usageSnapshot.agent(name)
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).dboardFont(size: 11)
                        Text(status(source)).dboardFont(size: 9).foregroundStyle(theme.current.textSecondary)
                    }
                    Spacer()
                    SkillUsageBadges(item: item, agent: name)
                }
            }
            Text("按技能名和已保存记录统计；读取说明不代表任务执行成功。")
                .dboardFont(size: 10).foregroundStyle(theme.current.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private func status(_ source: SkillUsageAgentData) -> String {
        if let error = source.error { return error }
        if !source.available { return source.counts.isEmpty ? "暂无已接入记录" : "历史缓存，当前无源日志" }
        if !source.complete { return "后台增量索引中" }
        let date = Date(timeIntervalSince1970: source.checkedAt).formatted(.dateTime.month().day().hour().minute())
        return (source.mode == "reads-partial" ? "部分读取记录 · " : "缓存更新 · ") + date
    }
}
