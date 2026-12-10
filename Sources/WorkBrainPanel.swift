import SwiftUI

struct WorkBrainPanelRow: Identifiable {
    enum Status: String, CaseIterable {
        case all = "全部"
        case active = "推进中"
        case queued = "待分析"
        case waiting = "等待中"
        case blocked = "待推进"
        case attention = "需要我"
        case result = "已有结果"

        var color: Color {
            switch self {
            case .active: return .accentColor
            case .attention, .blocked: return .orange
            case .result: return .green
            default: return .secondary
            }
        }
    }

    let item: DItem
    let entry: WorkBrainQueue.Entry
    let activity: WorkBrainActivity?
    let archived: Bool
    var currentAnalysis = true

    var id: String { item.id }

    var currentFrontendDelivery: WorkBrainFrontendDelivery? {
        guard entry.preflightTargets == WorkBrainPreflight.targets(item), let delivery = entry.frontendDelivery,
              delivery.version == WorkBrainFrontendDelivery.version(for: WorkBrainInput.changeRevision(item), deployments: entry.preflight ?? []) else { return nil }
        return delivery
    }

    var frontendAction: String? {
        guard let delivery = currentFrontendDelivery, delivery.verifiedAt == nil else { return nil }
        if delivery.attempted == true { return "已尝试更新前端文档，待核对原文档是否保存成功" }
        return delivery.error ?? "更新稿已准备，待工作大脑同步原文档"
    }

    var status: Status {
        if archived || item.status == .completed { return .result }
        if item.status == .suspended { return .waiting }
        if activity != nil { return .active }
        if entry.message?.state == .uncertain || entry.failedRevision != nil || entry.needsReplyAttention { return .attention }
        if entry.waiting != nil || entry.message?.state == .sending { return .waiting }
        if frontendAction != nil { return .attention }
        if entry.expedited || entry.analyzedRevision == nil || !currentAnalysis { return .queued }
        if entry.message?.state == .review || entry.pendingQuestion != nil { return .attention }
        if entry.replyWatch != nil || entry.followUpAt != nil { return .waiting }
        if entry.result?.waitReason?.trimmed.isEmpty == false { return .blocked }
        return entry.result == nil ? .queued : .result
    }

    func isVisible(in filter: Status) -> Bool {
        filter == .all || status == filter || status == .active
    }

    var summary: String {
        if archived || item.status == .completed { return "需求已完成" }
        if item.status == .suspended { return "需求已暂停" }
        if let activity { return activity.label }
        if let frontendAction, status == .attention { return frontendAction }
        if entry.needsReplyAttention, let message = entry.message { return "等待\(message.recipient)回复 · 可记录线下沟通" }
        if entry.hasNewOfflineReply, status == .queued { return "线下沟通已记录 · 等待分析" }
        if entry.verifiedPreflight, entry.analyzedRevision == nil, status == .queued || status == .waiting {
            return "预发已核实 · " + (entry.waiting ?? "等待分析下一步")
        }
        if status == .queued {
            let pendingDevelopment = entry.executionMode(changeRevision: WorkBrainInput.changeRevision(item)) == .development
            let queued = pendingDevelopment ? "待执行开发变更" : "等待分析"
            return entry.expedited ? "加急 · " + queued : queued
        }
        if entry.message?.state == .review, status == .attention, let message = entry.message {
            return "待确认发给\(message.recipient)的消息"
        }
        if status == .waiting, entry.waiting == nil {
            if entry.message?.state == .sending { return "正在确认 DWS 投递" }
            if let reason = entry.result?.waitReason, !reason.trimmed.isEmpty { return reason }
            if entry.followUpAt != nil { return "等待下次复查" }
        }
        if status == .blocked, let reason = entry.result?.waitReason { return reason }
        return entry.status
    }
}

struct WorkBrainPanel: View {
    @EnvironmentObject private var vm: DBoardViewModel

    var body: some View {
        WorkBrainPanelContent(archives: vm.demandArchives)
    }
}

private struct WorkBrainPanelContent: View {
    @EnvironmentObject private var vm: DBoardViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var archives: DemandArchiveStore
    @State private var filter: WorkBrainPanelRow.Status = .all
    @State private var selectedID: String?

    private var rows: [WorkBrainPanelRow] {
        var seen = Set<String>()
        let candidates = vm.items.map { ($0, false) } + archives.records.map { ($0.item, true) }
        return candidates.compactMap { item, archived in
            guard let entry = vm.workBrainEntries[item.id], seen.insert(item.id).inserted, !item.isIncident else { return nil }
            let activity = vm.workBrainActivity.flatMap { $0.demandID == item.id ? $0 : nil }
            return WorkBrainPanelRow(item: item, entry: entry, activity: activity, archived: archived,
                                     currentAnalysis: vm.hasCurrentWorkBrainAnalysis(item, entry: entry))
        }
    }

    var body: some View {
        let rows = rows
        let visible = rows.filter { $0.isVisible(in: filter) }
        let selected = visible.first { $0.id == selectedID } ?? visible.first
        VStack(alignment: .leading, spacing: 14) {
            overview(rows)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    taskList(rows, visible: visible, selected: selected).frame(minWidth: 310)
                    detail(selected).frame(minWidth: 285)
                }
                VStack(alignment: .leading, spacing: 12) {
                    taskList(rows, visible: visible, selected: selected)
                    detail(selected)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: 1150)
        .frame(maxWidth: .infinity)
        .disclosureGroupStyle(DemandKeyboardDisclosureStyle(verticalPadding: 8))
        .onAppear { archives.loadLocalIfNeeded() }
    }

    private func overview(_ rows: [WorkBrainPanelRow]) -> some View {
        let activity = vm.workBrainActivity
        let active = rows.first { $0.status == .active }
        let attention = rows.filter { $0.status == .attention }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: activity == nil ? "moon.zzz" : "brain.head.profile")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(activity == nil ? Color.secondary : Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(activity == nil ? Color.secondary.opacity(0.10) : Color.accentColor.opacity(0.14), in: Circle())
                    .symbolEffect(.pulse, options: .repeating, isActive: activity != nil && !reduceMotion)
                    .accessibilityHidden(true)
                Text(activity == nil ? "工作大脑 · 休息中" : "工作大脑 · 工作中")
                    .dboardFont(size: 14, weight: .semibold)
            }
            if let activity {
                if let active {
                    Button("\(active.id) · \(active.item.displayTitle)") {
                        filter = .active
                        selectedID = active.id
                    }.demandButtonStyle(WorkspaceActionStyle())
                } else {
                    Text(activity.demandID).fontWeight(.semibold)
                }
                Text(activity.label).foregroundStyle(.secondary)
            } else if !rows.isEmpty {
                let queued = rows.filter { $0.status == .queued }.count
                let waiting = rows.filter { $0.status == .waiting }.count
                let blocked = rows.filter { $0.status == .blocked }.count
                Text("\(queued) 项待分析 · \(waiting) 项等待中 · \(blocked) 项待推进").foregroundStyle(.secondary)
            }
            if attention > 0 {
                Button("查看 \(attention) 项待处理") { filter = .attention; selectedID = nil }
                    .demandButtonStyle(WorkspaceActionStyle(prominent: true))
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .workspaceSurface()
    }

    private func taskList(_ rows: [WorkBrainPanelRow], visible: [WorkBrainPanelRow], selected: WorkBrainPanelRow?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("托管需求").dboardFont(size: 14, weight: .semibold)
            Picker("按状态筛选", selection: $filter) {
                ForEach(WorkBrainPanelRow.Status.allCases, id: \.self) { status in
                    let count = status == .all ? rows.count : rows.filter { $0.status == status }.count
                    Text("\(status.rawValue) \(count)").tag(status)
                }
            }.labelsHidden()
            if visible.isEmpty {
                Text(rows.isEmpty ? "还没有托管需求。可在需求卡点「交给工作大脑」。" : "这个状态下没有需求。")
                    .foregroundStyle(.secondary)
                if rows.isEmpty {
                    Button("查看需求") { vm.showDemands() }.demandButtonStyle(WorkspaceActionStyle())
                }
            }
            ForEach(visible) { row in
                Button { selectedID = row.id } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("\(row.id) · \(row.item.displayTitle)").fontWeight(.semibold)
                            Spacer(minLength: 4)
                            Text(row.status.rawValue).foregroundStyle(row.status.color).fixedSize()
                        }
                        Text(row.summary).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .padding(7).frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected?.id == row.id ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        if row.status == .active {
                            let border = RoundedRectangle(cornerRadius: 6)
                            ZStack {
                                border.strokeBorder(Color.accentColor.opacity(reduceMotion ? 0.85 : 0.36), lineWidth: 1.5)
                                if !reduceMotion {
                                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.8) / 2.8
                                        border.strokeBorder(
                                            AngularGradient(colors: [.clear, .clear, .accentColor, .clear],
                                                            center: .center, angle: .degrees(360 * phase)),
                                            lineWidth: 2
                                        )
                                    }
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected?.id == row.id ? .isSelected : [])
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .workspaceSurface()
    }

    @ViewBuilder
    private func detail(_ row: WorkBrainPanelRow?) -> some View {
        if let row {
            VStack(alignment: .leading, spacing: 11) {
                Text("进度与下一步").dboardFont(size: 14, weight: .semibold)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(row.id) · \(row.item.displayTitle)").dboardFont(size: 16, weight: .semibold)
                    Spacer(minLength: 0)
                    if !row.archived && (row.item.status == .pending || row.item.status == .inProgress) {
                        Button(row.entry.expedited ? "取消加急" : "加急", systemImage: "bolt") {
                            selectedID = row.id
                            filter = .all
                            vm.toggleWorkBrainExpedite(row.id)
                        }
                        .demandButtonStyle(WorkspaceActionStyle())
                        .fixedSize()
                    }
                }
                if !row.archived && (row.item.status == .pending || row.item.status == .inProgress) {
                    Toggle("提交推送前由我复核", isOn: Binding(
                        get: { row.entry.requiresDeliveryReview },
                        set: { vm.setWorkBrainDeliveryReview(row.id, required: $0) }
                    ))
                    .disabled(vm.workBrainActivity?.demandID == row.id)
                    .help("开启时确认提交范围后推送；关闭后允许工作大脑自动向登记的开发分支提交并推送。")
                }
                if let frontendAction = row.frontendAction, row.activity == nil {
                    fact("当前卡点", frontendAction)
                } else if row.status == .blocked || row.status == .waiting {
                    fact("当前卡点", row.entry.waiting ?? row.entry.result?.waitReason ?? row.summary)
                }
                if let action = row.entry.pendingPushAction, row.entry.requiresDeliveryReview,
                   row.entry.authorizedPushRevision == nil, row.status == .blocked {
                    fact("需要你做什么", "确认以下范围可提交并推送。确认后，工作大脑会回读远端提交并继续安排下一步。")
                    let branches = row.item.executionRepositories.map { URL(fileURLWithPath: $0.path).lastPathComponent + " · " + $0.branch }
                    if !branches.isEmpty { fact("D 单登记的开发分支", branches.joined(separator: "\n")) }
                    if let message = action.message { fact("提交说明", message) }
                    if let checkout = action.checkout { fact("隔离工作树", checkout) }
                    if let files = action.files, !files.isEmpty {
                        DisclosureGroup("待提交文件（\(files.count)）") {
                            fact("文件清单", files.joined(separator: "\n"))
                        }
                    }
                    Button("确认提交并推送") { vm.approveWorkBrainPush(row.id) }
                        .demandButtonStyle(WorkspaceActionStyle(prominent: true))
                } else if row.status == .blocked {
                    fact("需要你做什么", "当前没有待答问题。可补充最新进展。")
                }
                WorkBrainDeliveryStatusView(item: row.item, entry: row.entry).id(row.id)
                let uncommitted = row.entry.codeChanges?.isEmpty == false
                if row.activity == nil, row.entry.waiting == nil, uncommitted, row.entry.pendingPushAction == nil {
                    fact("现状", "隔离工作树有未提交代码，目前没有待你复核的提交请求。")
                    if let summary = row.entry.result?.summary {
                        DisclosureGroup("查看执行分析") { Text(summary).textSelection(.enabled) }
                    }
                } else {
                    fact("现状", row.activity != nil ? row.summary : (row.entry.result?.summary ?? row.summary))
                }
                WorkBrainGatewaySummary(item: row.item, entry: row.entry)
                if let receipts = row.entry.deliveryReceipts, !receipts.isEmpty {
                    DisclosureGroup("交付动作回执") {
                        ForEach(Array(receipts.enumerated()), id: \.offset) { _, receipt in
                            fact(receipt.succeeded ? "已执行" : "待核实或未执行", receipt.detail)
                        }
                    }
                }
                if let activity = row.activity {
                    fact("为什么先做这项", activity.selectionReason)
                } else if let reason = row.entry.message?.state == .review && row.status == .attention
                    ? row.entry.message?.reason : row.entry.result?.decisionReason,
                          !reason.trimmed.isEmpty, row.status != .queued, !row.entry.hasNewOfflineReply {
                    fact("判断依据", reason)
                }
                if let retry = row.entry.retryAt ?? row.entry.replyWatch?.nextCheck ?? row.entry.followUpAt, row.status == .waiting {
                    fact("复查时间", retry.formatted(date: .abbreviated, time: .shortened))
                }
                if row.frontendAction == nil, row.status != .queued && row.status != .active,
                   !row.entry.hasNewOfflineReply, let next = row.entry.result?.nextStep {
                    fact(row.status == .blocked ? "接续建议 · 尚未执行" : "下一步", next)
                }
                WorkBrainDrawingButton(item: row.item).id(row.id)
                WorkBrainFrontendDocumentLink(item: row.item, entry: row.entry, archived: row.archived).id(row.id)
                if !row.archived && (row.item.status == .pending || row.item.status == .inProgress),
                   row.entry.pendingQuestion != nil || row.entry.failedRevision != nil || row.entry.message != nil
                   || row.entry.messageHistory?.isEmpty == false || row.entry.reply != nil || row.entry.offlineReply != nil {
                    WorkBrainCard(id: row.id, entry: row.entry, interactionOnly: true) {
                        selectedID = row.id
                        filter = .all
                    }.id(row.id)
                }
                if !row.archived && (row.item.status == .pending || row.item.status == .inProgress) {
                    WorkBrainProgressActions(row: row).id(row.id)
                }
                if let deployments = row.entry.preflight, !deployments.isEmpty {
                    let localChanges = row.entry.codeChanges?.isEmpty == false
                    let developmentPending = row.entry.executionMode(changeRevision: WorkBrainInput.changeRevision(row.item)) == .development
                    let preflightLabel = localChanges || developmentPending ? "预发运行制品 · 本轮改动待核验"
                        : (row.entry.verifiedPreflight ? "预发已核实" : "预发核验 · 有缺项")
                    DisclosureGroup(preflightLabel) {
                        ForEach(Array(deployments.enumerated()), id: \.offset) { _, deployment in
                            fact(deployment.service, deployment.summary)
                        }
                        if let checked = row.entry.preflightAt {
                            fact("最近核验", checked.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                }
                if let changes = row.entry.codeChanges, !changes.isEmpty {
                    DisclosureGroup("查看本地代码改动") {
                        ForEach(changes, id: \.path) { change in
                            fact(change.path, change.files)
                        }
                    }
                }
                DisclosureGroup("查看关联记录") {
                    if let ddl = row.item.deadline { fact("截止时间", ddl) }
                    if !row.entry.changeIDs.isEmpty { fact("已登记变更", row.entry.changeIDs.joined(separator: "、")) }
                    if let milestone = row.item.milestones.last { fact("D 单进展", milestone.content) }
                    if let session = row.entry.sessionID, row.entry.sessionWorkspace != nil { fact("Qwen Code 会话", session) }
                    if let dispatched = row.entry.lastModelDispatchAt {
                        fact("上次派发 Qwen Code", dispatched.formatted(date: .abbreviated, time: .shortened))
                    }
                    if row.item.deadline == nil, row.entry.changeIDs.isEmpty, row.item.milestones.isEmpty, row.entry.sessionID == nil {
                        Text("暂无记录").foregroundStyle(.secondary)
                    }
                }
                if !row.archived && (row.item.status == .pending || row.item.status == .inProgress) {
                    Button("编辑需求对接人") { vm.openDemandEditor(.details, item: row.item) }
                        .demandButtonStyle(WorkspaceActionStyle())
                }
                Button("打开原 D 单") {
                    vm.focusItem(row.id)
                }.demandButtonStyle(WorkspaceActionStyle())
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .workspaceSurface()
        }
    }

    private func fact(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).dboardFont(size: 11).foregroundStyle(.secondary)
            Text(text).textSelection(.enabled)
        }
    }
}

private struct WorkBrainFrontendDocumentLink: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let item: DItem
    let entry: WorkBrainQueue.Entry
    let archived: Bool
    @State private var document: URL?

    var body: some View {
        Group {
            if let document {
                let version = WorkBrainFrontendDelivery.version(for: WorkBrainInput.changeRevision(item), deployments: entry.preflight ?? [])
                let delivery = entry.frontendDelivery.flatMap { $0.url == document && $0.version == version ? $0 : nil }
                VStack(alignment: .leading, spacing: 5) {
                    Text("前端接入文档").fontWeight(.semibold)
                    if let verified = delivery?.verifiedAt {
                        Text("本轮已更新并读回核实 · " + verified.formatted(date: .abbreviated, time: .shortened))
                        Text(delivery?.notificationStatus(in: entry) ?? "前端通知尚未起草")
                    } else {
                        Text(delivery == nil ? "本轮更新尚未核实" : "本轮更新稿已准备，待写回原文档")
                    }
                    Link(document.absoluteString, destination: document).lineLimit(2).textSelection(.enabled)
                    if let delivery, let error = delivery.error { Text(error).foregroundStyle(.orange) }
                    if let delivery, !archived, (item.status == .pending || item.status == .inProgress),
                       delivery.notificationID == nil {
                        if delivery.verifiedAt == nil {
                            DisclosureGroup("查看本轮更新稿") {
                                Text(delivery.edits?.map(\.markdown).joined(separator: "\n\n") ?? delivery.note).textSelection(.enabled)
                            }
                        }
                        if delivery.error != nil {
                            let label = delivery.verifiedAt != nil ? "重试起草前端通知" : (delivery.attempted == true ? "核对原文档" : "重试同步原文档")
                            Button(label) { vm.syncWorkBrainFrontendDocument(item.id, expected: delivery) }
                                .demandButtonStyle(WorkspaceActionStyle())
                                .disabled(vm.workBrainActivity != nil || entry.message?.state == .review || entry.message?.state == .sending || entry.message?.state == .uncertain)
                        }
                    }
                }
            }
        }
        .task(id: item.id) {
            let item = item
            let result = await Task.detached(priority: .utility) {
                try? WorkBrainDemandContext.read(item).frontendDocument
            }.value
            if !Task.isCancelled { document = result }
        }
    }
}

private struct WorkBrainDeliveryStatusView: View {
    let item: DItem
    let entry: WorkBrainQueue.Entry
    @State private var rows: [WorkBrainDeliveryStatus]?
    @State private var refresh = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("代码与交付状态").fontWeight(.semibold)
                Spacer()
                Button("刷新状态", systemImage: "arrow.clockwise") { refresh += 1 }
                    .demandButtonStyle(WorkspaceActionStyle())
            }
            if let rows {
                if rows.isEmpty { Text("D 单尚未登记开发仓库").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.service).fontWeight(.semibold)
                        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                            line("开发分支", row.branch)
                            line("代码改动", row.edit)
                            line("提交", row.commit)
                            line("推送", row.push)
                            line("合并", row.merge)
                            line("本轮预发", row.preflight)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                }
            } else {
                ProgressView("正在核对 Git 与预发记录").controlSize(.small)
            }
        }
        .task(id: [item.id, String(refresh), String(describing: item.executionRepositories), String(describing: item.environmentRepositories),
                   String(describing: entry.lastModelDispatchAt), String(describing: entry.codeChanges), String(describing: entry.preflightAt),
                   String(describing: entry.deliveryReceipts?.last?.detail)]) {
            let item = item
            let changes = entry.codeChanges ?? []
            let deployments = entry.preflight ?? []
            let checkedAt = entry.preflightAt
            let receipts = entry.deliveryReceipts ?? []
            let evidence = await Task.detached(priority: .utility) {
                WorkBrainDeliveryStatus.inspect(item: item, changes: changes, deployments: deployments, checkedAt: checkedAt, receipts: receipts)
            }.value
            if !Task.isCancelled { rows = evidence }
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .top) {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled)
        }
    }
}

private struct WorkBrainProgressActions: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let row: WorkBrainPanelRow
    @State private var progress = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let release = row.entry.preflightReleaseStatus {
                Text(release).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if row.entry.message?.state != .sending && row.entry.message?.state != .uncertain {
                DisclosureGroup("补充进展或纠正判断") {
                    TextField("例如：预发制品号、网关同步结果或联调结果", text: $progress, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Button("保存并重新判断") {
                        if vm.recordWorkBrainProgress(row.id, text: progress) { progress = "" }
                    }
                    .demandButtonStyle(WorkspaceActionStyle())
                    .disabled(progress.trimmed.isEmpty || progress.utf8.count > 8_192)
                }
            }
        }
    }
}

private struct WorkBrainDrawingButton: View {
    let item: DItem
    @State private var drawing: URL?

    var body: some View {
        Group {
            if let drawing {
                Button("打开 D 单技术原图", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                    ExcalidrawWindowManager.shared.open(drawing)
                }
                .demandButtonStyle(WorkspaceActionStyle())
                .help(drawing.path)
            } else {
                DemandArtifactsButton(item: item)
            }
        }
        .task(id: item.id + (item.technicalPlan?.revision ?? "")) {
            let id = item.id
            let markdown = item.technicalPlan?.markdown ?? ""
            drawing = await Task.detached(priority: .utility) {
                WorkBrainTechnicalDrawing.locate(demandID: id, markdown: markdown)
            }.value
        }
    }
}
