import SwiftUI

/// 需求阶段与组员角色分开统计；开发负责人、开发协作和测试关联都参与人员计数。
enum ReqFlowWorkStage: String, CaseIterable {
    case waiting = "待开始"
    case developing = "开发中"
    case following = "测试 / 待验收"
    case paused = "暂停 / 其他"

    static func stage(for item: BizPRDItem) -> Self? {
        if item.completedForMe || ["XQWC", "XQGB", "YQX"].contains(item.code)
            || ["需求完成", "已驳回", "已取消"].contains(item.status) { return nil }
        switch item.code {
        case "YTJ", "YJS", "YJSR", "SJWC", "FASJWC": return .waiting
        case "KFZ": return .developing
        case "KFWC", "CSZ", "YCS", "CSWC", "CPYSZ": return .following
        default:
            switch item.status {
            case "已提交", "已接收", "方案设计完成": return .waiting
            case "开发中": return .developing
            case "开发完成", "测试中", "测试完成", "承接人验收中": return .following
            default: return .paused
            }
        }
    }

    var tint: Color {
        switch self {
        case .waiting: return .orange
        case .developing: return .blue
        case .following: return .purple
        case .paused: return .secondary
        }
    }
}

enum ReqFlowMemberRole: String {
    case development = "开发"
    case testing = "测试"
    var busyTitle: String { self == .testing ? "测试中" : "开发中" }
}

struct ReqFlowGroupMember {
    let name: String
    let role: ReqFlowMemberRole
}

struct ReqFlowMemberLoad: Identifiable {
    let name: String
    let role: ReqFlowMemberRole
    let items: [BizPRDItem]
    var id: String { name }

    func stage(for item: BizPRDItem) -> ReqFlowWorkStage? {
        guard let stage = ReqFlowWorkStage.stage(for: item) else { return nil }
        guard role == .testing else { return stage }
        if ["CSZ", "YCS"].contains(item.code) || item.status == "测试中" { return .developing }
        if stage == .waiting || stage == .developing || item.code == "KFWC" || item.status == "开发完成" {
            return .waiting
        }
        return stage
    }

    func count(_ stage: ReqFlowWorkStage) -> Int {
        items.filter { self.stage(for: $0) == stage }.count
    }
    var activeCount: Int { items.filter { stage(for: $0) != nil }.count }
    var available: Bool { count(.waiting) == 0 && count(.developing) == 0 }
}

struct ReqFlowWorkload {
    // dept 表示需求有车主组角色参与，不证明开发负责人属于车主组。
    // 用户已确认以下人员不属于车主组；按规范化姓名排除工号和花名变体。
    static let nonCarOwnerMembers: Set<String> = ["闫现超", "钱丽朋"]

    // 当前页面已有的八位开发，加上用户补充的四位组员。名单不从跨组协作字段扩张。
    static let carOwnerRoster: [ReqFlowGroupMember] =
        ["周子涵", "周洋", "张华康", "杜明明", "王超", "裘烈", "郭彬杰", "黄玉标", "韦东东", "夏飞"]
            .map { ReqFlowGroupMember(name: $0, role: .development) }
        + ["张震", "肖雨萌"].map { ReqFlowGroupMember(name: $0, role: .testing) }

    let items: [BizPRDItem]
    let members: [ReqFlowMemberLoad]

    init(items: [BizPRDItem], roster: [ReqFlowGroupMember] = Self.carOwnerRoster) {
        var seen = Set<Int>()
        let departmentItems = items.filter { $0.scopes.contains("dept") && seen.insert($0.id).inserted }
        self.items = departmentItems
        var seenNames = Set<String>()
        members = roster.filter {
            !Self.nonCarOwnerMembers.contains(Self.personName($0.name))
                && !Self.personName($0.name).isEmpty && seenNames.insert(Self.personName($0.name)).inserted
        }.map { member in
            let name = Self.personName(member.name)
            let associated = departmentItems.filter { item in
                let people = member.role == .testing ? (item.testTeam ?? []) : ([item.dev ?? ""] + (item.devTeam ?? []))
                return people.contains { Self.personName($0) == name }
            }
            return ReqFlowMemberLoad(name: name, role: member.role, items: associated.sorted(by: BizMapViewModel.prdSort))
        }
            .sorted {
                if $0.role != $1.role { return $0.role == .development }
                if $0.available != $1.available { return !$0.available }
                if $0.count(.developing) != $1.count(.developing) { return $0.count(.developing) > $1.count(.developing) }
                if $0.activeCount != $1.activeCount { return $0.activeCount > $1.activeCount }
                return $0.name < $1.name
            }
    }

    static func personName(_ raw: String?) -> String {
        var name = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        name = name.replacingOccurrences(of: #"^\d+\s*[-－]\s*"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: #"[（(].*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ["-", "--", "未分配", "待分配", "无"].contains(name) ? "" : name
    }

    var activeCount: Int { items.filter { ReqFlowWorkStage.stage(for: $0) != nil }.count }
    func count(_ stage: ReqFlowWorkStage) -> Int { items.filter { ReqFlowWorkStage.stage(for: $0) == stage }.count }
    var availableMembers: [ReqFlowMemberLoad] { members.filter(\.available) }
    var unassignedCount: Int {
        items.filter { Self.personName($0.dev).isEmpty && ReqFlowWorkStage.stage(for: $0) != nil }.count
    }
    var crossGroupCount: Int {
        items.filter { Self.nonCarOwnerMembers.contains(Self.personName($0.dev)) && ReqFlowWorkStage.stage(for: $0) != nil }.count
    }
}

struct ReqFlowWorkloadView: View {
    let workload: ReqFlowWorkload
    let generated: String?
    @Binding var selectedMember: String?
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var fm: FontManager
    @State private var viewMode = ReqFlowWorkloadMode.people
    @State private var memberItems: [BizPRDItem]?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "chart.bar.xaxis").foregroundStyle(theme.current.accentPrimary)
                Text("车主组 · 需求现状").font(fm.font(14).weight(.semibold))
                Spacer()
                workloadModeTabs
            }
            if viewMode == .completed {
                ReqFlowCompletedView(revision: generated, person: selectedMember ?? "")
            } else if viewMode == .estimate {
                ReqFlowEstimateView(revision: generated)
            } else {
                currentWorkload
            }
            if viewMode != .completed, viewMode != .estimate, let member = selectedMember {
                memberDemandSection(member)
            }
        }
        .foregroundStyle(theme.current.textPrimary)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.current.cardFill.opacity(theme.current.cardFillOpacity)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.current.accentPrimary.opacity(0.20), lineWidth: 1))
    }

    /// 点人员卡片后就地列出其关联需求；时间轴模式下改从历史明细取，
    /// 覆盖不在当前 PRD 快照里的需求（如开发中但未标注进快照的）。
    @ViewBuilder private func memberDemandSection(_ member: String) -> some View {
        let items = (memberItems ?? workload.members.first { $0.name == member }?.items ?? [])
            .filter { ReqFlowWorkStage.stage(for: $0) != nil }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("\(member) · 关联的需求").font(fm.font(13).weight(.semibold))
                    .foregroundStyle(theme.current.accentPrimary)
                Text("\(items.count)").font(fm.font(11))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(theme.current.separator.opacity(0.5)))
                    .foregroundStyle(theme.current.textSecondary)
                if viewMode == .timeline, memberItems == nil { ProgressView().controlSize(.mini) }
                Spacer()
            }
            if items.isEmpty {
                Text(memberItems == nil && viewMode == .timeline ? "正在读取历史需求…" : "该成员当前没有未完成需求")
                    .font(fm.font(12)).foregroundStyle(theme.current.textSecondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 8)], spacing: 8) {
                    ForEach(items) { item in
                        memberDemandRow(item)
                    }
                }
            }
        }
        .task(id: member + String(describing: viewMode)) {
            memberItems = nil
            guard viewMode == .timeline else { return }
            let window = Int(Date().timeIntervalSince1970 / (12 * 60 * 60))
            if let snapshot = try? await ReqFlowHistoryStore.shared.load(range: .recent(), revision: "timeline-\(window)") {
                guard !Task.isCancelled else { return }
                memberItems = snapshot.workload.members.first { $0.name == member }?.items ?? []
            }
        }
    }

    private func memberDemandRow(_ item: BizPRDItem) -> some View {
        let stage = ReqFlowWorkStage.stage(for: item)
        return VStack(alignment: .leading, spacing: 5) {
            if let url = URL(string: item.url), url.scheme == "https" {
                Link("\(item.no)  \(item.name) ↗", destination: url)
                    .font(fm.font(12.5).weight(.medium)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(item.no)  \(item.name)").font(fm.font(12.5).weight(.medium)).lineLimit(2)
            }
            HStack(spacing: 8) {
                Text(item.status)
                    .font(fm.font(11.5).weight(.medium))
                    .foregroundStyle(stage?.tint ?? theme.current.textSecondary)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background((stage?.tint ?? theme.current.textSecondary).opacity(0.10), in: Capsule())
                if let developer = item.dev, !developer.isEmpty {
                    Text(ReqFlowWorkload.personName(developer)).font(fm.font(11.5))
                        .foregroundStyle(theme.current.textSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.current.accentPrimary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private var currentWorkload: some View {
        Group {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                metric("未完成需求", value: workload.activeCount, detail: "组内相关需求（含跨组）", tint: theme.current.accentPrimary)
                metric("待开始", value: workload.count(.waiting), detail: "提交 / 方案就绪", tint: .orange)
                metric("开发中", value: workload.count(.developing), detail: "当前开发阶段", tint: .blue)
                metric("测试 / 待验收", value: workload.count(.following), detail: "含开发完成", tint: .purple)
                metric("空闲参考", value: workload.availableMembers.count, detail: "无待办、角色进行中", tint: theme.current.accentPrimary)
            }
            HStack(spacing: 8) {
                Text(viewMode == .people ? "人员需求分布" : "需求占用记录").font(fm.font(13).weight(.semibold))
                Spacer()
                if selectedMember != nil {
                    Button("清除人员筛选") { selectedMember = nil }
                        .buttonStyle(DBoardPlainButtonStyle()).font(fm.font(11)).foregroundStyle(theme.current.accentPrimary)
                }
            }
            if viewMode == .timeline {
                ReqFlowTimelineView(workload: workload, generated: generated, selectedMember: $selectedMember)
            } else if workload.members.isEmpty {
                Text("暂无车主组成员信息").font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                    ForEach(workload.members) { member in
                        Button { selectedMember = selectedMember == member.name ? nil : member.name } label: {
                            memberCard(member)
                        }
                        .buttonStyle(DBoardPlainButtonStyle())
                        .help("查看 \(member.name) 关联的需求；再次点击取消筛选")
                        .accessibilityLabel("\(member.name)，\(member.role.rawValue)，\(member.activeCount) 个未完成需求，\(member.count(.developing)) 个\(member.role.busyTitle)")
                        .accessibilityAddTraits(selectedMember == member.name ? .isSelected : [])
                    }
                }
            }
            if viewMode == .people && !workload.availableMembers.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text("空闲参考").font(fm.font(13).weight(.medium)).foregroundStyle(theme.current.accentPrimary)
                    Text(workload.availableMembers.map(\.name).joined(separator: "、"))
                        .font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

        }
    }

    private var workloadModeTabs: some View {
        HStack(spacing: 4) {
            ForEach(ReqFlowWorkloadMode.allCases, id: \.self) { mode in
                let isSelected = viewMode == mode
                Button {
                    viewMode = mode
                } label: {
                    Text(mode.rawValue)
                        .font(fm.font(12).weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.current.accentPrimary : theme.current.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 28)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 8).fill(theme.current.accentPrimary.opacity(0.11))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .demandButtonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("reqflow-workload-\(String(describing: mode))")
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("统计视角")
    }

    private func metric(_ title: String, value: Int, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
            Text("\(value)").font(fm.font(25).weight(.semibold)).monospacedDigit().foregroundStyle(tint)

        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.06)))
    }

    private func memberCard(_ member: ReqFlowMemberLoad) -> some View {
        let selected = selectedMember == member.name
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(member.name).font(fm.font(14).weight(.semibold)).lineLimit(1)
                Text(member.role.rawValue).font(fm.font(12)).foregroundStyle(theme.current.textSecondary)
                Spacer(minLength: 4)
                Text(member.available ? "空闲" : "有安排")
                    .font(fm.font(12)).foregroundStyle(member.available ? theme.current.accentPrimary : theme.current.textSecondary)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.current.accentPrimary) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(member.activeCount)").font(fm.font(21).weight(.semibold)).monospacedDigit()
                Text("个需求").font(fm.font(13)).foregroundStyle(theme.current.textSecondary)
                Spacer(minLength: 4)
                if member.count(.developing) > 0 {
                    Text("\(member.role.busyTitle) \(member.count(.developing))")
                        .font(fm.font(13)).foregroundStyle(.blue)
                } else if member.count(.waiting) > 0 {
                    Text("\(member.role == .testing ? "待测" : "待开始") \(member.count(.waiting))")
                        .font(fm.font(13)).foregroundStyle(.orange)
                }
            }
        }
        .foregroundStyle(theme.current.textPrimary)
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.current.accentPrimary.opacity(selected ? 0.12 : 0.035)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? theme.current.accentPrimary : theme.current.textMuted.opacity(0.18), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}
