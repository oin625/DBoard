import SwiftUI
import AppKit

enum WorkspaceDemandSection: String {
    case overview, workflow, delivery
}

struct WorkspaceDemandAction {
    let title: String
    let reason: String

    static func current(for item: DItem) -> Self? {
        guard item.status == .inProgress else { return nil }
        switch item.demandPhase {
        case .waitingAcceptance:
            return Self(title: "确认验收", reason: "联调已通过，可以核对交付并确认验收")
        case .changeReview:
            return Self(title: "核对追加变更", reason: "追加变更使旧核验结论需要复查")
        case .integrating:
            return Self(title: "继续联调", reason: item.workflow?.manualAcceptanceCode != nil
                        ? "代码待复核，请复测后确认通过" : "联调待确认，可记录问题或确认通过")
        default: return nil
        }
    }
}

enum WorkspaceDemandQueue {
    static func waiting(in items: [DItem]) -> [DItem] {
        items.filter { WorkspaceDemandAction.current(for: $0) != nil }.sorted { $0.priority < $1.priority }
    }

    static func recent(in items: [DItem], ids: [String], excluding waitingIDs: Set<String>) -> [DItem] {
        let active = Dictionary(DemandMatrix.openItems(items).filter { !waitingIDs.contains($0.id) }
            .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { active[$0] }
    }
}

struct WorkspaceOverview: View {
    @EnvironmentObject var vm: DBoardViewModel
    @ObservedObject private var recents = DemandQuickOpenRecents.shared
    var openDemand: ((DItem, WorkspaceDemandSection) -> Void)? = nil

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 0) {
                metric("紧急", vm.urgentCount, symbol: "bolt.fill", color: vm.urgentCount > 0 ? .red : .secondary) {
                    vm.showDemands(.urgent)
                }
                Divider().frame(height: 28)
                metric("进行中", vm.inProgressCount, symbol: "circle.lefthalf.filled", color: .accentColor) {
                    vm.showDemands(.inProgress)
                }
                Divider().frame(height: 28)
                metric("今日零碎", vm.totalCount - vm.doneCount, symbol: "checklist", color: .secondary) {
                    vm.workspacePage = .todos
                }
            }
            .padding(.vertical, 6)
            .workspaceSurface()
            .padding(.horizontal, 20)
            CockpitSection()
            OverviewDemandSection { open($0, section: .overview) }
            TodaySection(compactWhenEmpty: true)
            workspaceQueue
        }
        .padding(.top, 18).padding(.bottom, 20)
    }

    private var workspaceQueue: some View {
        let waiting = WorkspaceDemandQueue.waiting(in: vm.items)
        let recent = WorkspaceDemandQueue.recent(in: vm.items, ids: recents.ids, excluding: Set(waiting.map(\.id)))
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("待我处理").dboardFont(size: 15, weight: .semibold)
                if waiting.isEmpty {
                    Text("暂无待核验、联调或验收的需求")
                        .dboardFont(size: 12).foregroundStyle(.secondary)
                }
                ForEach(vm.workspaceWaitingExpanded ? waiting : Array(waiting.prefix(4)), id: \.id) { item in
                    if let action = WorkspaceDemandAction.current(for: item) {
                        WorkspaceDemandRow(item: item, detail: action.reason, actionTitle: action.title) {
                            open(item, section: .workflow)
                        }
                        .accessibilityIdentifier("workspace-waiting-" + item.id)
                        .workspaceKeyboardControl("workspace-waiting-" + item.id)
                        .id("workspace-waiting-" + item.id)
                    }
                }
                if waiting.count > 4 {
                    Button(vm.workspaceWaitingExpanded ? "收起" : "展开其余 \(waiting.count - 4) 条") {
                        vm.workspaceWaitingExpanded.toggle()
                    }
                    .demandButtonStyle(.plain).dboardFont(size: 12)
                }
            }
            if !recent.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    Text("最近打开").dboardHeading(size: 15)
                    ForEach(recent.prefix(3), id: \.id) { item in
                        WorkspaceDemandRow(item: item, detail: item.demandStatusLabel) {
                            open(item, section: vm.recentDemandSection(for: item))
                        }
                        .accessibilityIdentifier("workspace-recent-" + item.id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).workspaceSurface().padding(.horizontal, 20)
    }

    private func open(_ item: DItem, section: WorkspaceDemandSection) {
        if let openDemand { openDemand(item, section) }
        else { vm.openWorkspaceDemandWindow(item, section: section) }
    }

    private func metric(_ title: String, _ value: Int, symbol: String, color: Color,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(color)
                Text("\(max(value, 0))").monospacedDigit()
                Text(title).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }.dboardFont(size: 12)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(DBoardPlainButtonStyle()).accessibilityLabel("\(title)，\(value) 项")
    }
}

struct WorkspaceDemandRow: View {
    @EnvironmentObject private var vm: DBoardViewModel
    @EnvironmentObject private var theme: ThemeManager
    let item: DItem
    let detail: String
    var actionTitle: String? = nil
    var selectionID: String? = nil
    let open: () -> Void

    var body: some View {
        let selected = vm.selectedID == (selectionID ?? item.id)
        Button(action: open) {
            HStack(spacing: 8) {
                Circle().fill(item.priority.color).frame(width: 5, height: 5).accessibilityHidden(true)
                Text(item.id).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTitle).dboardHeading(size: 13, weight: .medium).lineLimit(2)
                    Text(detail).dboardFont(size: 11).foregroundStyle(theme.current.textPrimary.opacity(0.76)).lineLimit(2)
                }
                Spacer(minLength: 4)
                if let actionTitle {
                    Text(actionTitle).dboardFont(size: 11, weight: .medium).foregroundStyle(Color.accentColor)
                }
                Image(systemName: "chevron.right").dboardFont(size: 10).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, theme.current.visualStyle == .paper ? 14 : 10)
            .padding(.vertical, theme.current.visualStyle == .paper ? 11 : (theme.current.visualStyle == .studio ? 6 : 7))
            .background { ThemeDemandRowBackground(palette: theme.current, selected: selected) }
            .contentShape(Rectangle())
        }
        .demandButtonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct WorkspaceDemandDetail: View {
    @EnvironmentObject private var vm: DBoardViewModel

    var body: some View {
        Group {
            if let id = vm.selectedID, let item = vm.items.first(where: { $0.id == id }) {
                WorkspaceDemandScroll(item: item, section: vm.workspaceDemandSection,
                                      reveal: vm.workspaceDetailReveal, isolatedExpansion: true,
                                      workspaceKeyboard: true, fadesContent: vm.workspaceFadingDemandID == item.id, detach: {
                    vm.openWorkspaceDemandWindow(item, section: vm.workspaceDemandSection)
                }, close: { vm.selectedID = nil })
                .id(item.id)
            } else if let id = vm.selectedID,
                      let record = vm.demandArchives.records.first(where: { $0.id == id }) {
                ScrollView {
                    DemandArchiveSection(store: vm.demandArchives, filteredRecords: [record], embedded: true)
                }.id(record.id)
            } else {
                EmptyWorkspaceState(icon: "sidebar.right", title: "选择一条需求",
                                    detail: "可以从待处理、四象限或列表打开。")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("workspace-demand-detail")
    }
}

struct WorkspaceDemandScroll: View {
    @EnvironmentObject private var vm: DBoardViewModel
    @EnvironmentObject private var theme: ThemeManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: DItem
    let section: WorkspaceDemandSection
    var reveal: UUID? = nil
    let isolatedExpansion: Bool
    var workspaceKeyboard = false
    var fadesContent = false
    var detach: (() -> Void)? = nil
    var close: (() -> Void)? = nil
    @State private var workflowJump: UUID?
    @State private var didRevealContent = false

    private static func headerAction(for item: DItem) -> WorkspaceDemandAction? {
        item.demandPhase == .integrating ? nil : WorkspaceDemandAction.current(for: item)
    }

    static func keyboardActions(for item: DItem) -> [String] {
        let inline: [String]
        switch item.demandPhase {
        case .changeReview: inline = ["integration-confirm-started-"]
        case .integrating: inline = ["integration-pass-", "integration-record-"]
        case .waitingAcceptance: inline = ["workspace-detail-accept-"]
        default: inline = []
        }
        let header = headerAction(for: item) == nil ? [] : ["workspace-detail-action-"]
        let pause = item.status == .inProgress || item.status == .suspended ? ["workspace-detail-pause-"] : []
        return (header + inline + ["workspace-detail-edit-"] + pause).map { $0 + item.id }
    }

    var body: some View {
        let workflowBeforeSummary = workspaceKeyboard && section == .workflow
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if isolatedExpansion {
                    header { workflowJump = UUID() }
                    Divider()
                }
                ScrollView {
                    ItemCardView(item: item, isolatedExpansion: isolatedExpansion,
                                 prioritizesWorkflow: workspaceKeyboard || section == .workflow || workflowJump != nil,
                                 workflowBeforeSummary: workflowBeforeSummary,
                                 scrollsToWorkflow: section == .workflow || workflowJump != nil,
                                 workspaceKeyboard: workspaceKeyboard, showsStickyHeader: isolatedExpansion,
                                 revealDelivery: section == .delivery)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, isolatedExpansion ? 0 : 12)
                        .opacity(fadesContent && !reduceMotion && !didRevealContent ? 0.76 : 1)
                        .id(WorkspaceDemandSection.overview)
                }
                .accessibilityIdentifier("workspace-detail-scroll")
            }
            .onChange(of: reveal) { _, _ in
                workflowJump = nil
                if workspaceKeyboard { proxy.scrollTo(WorkspaceDemandSection.overview, anchor: .top) }
            }
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(fadesContent && !reduceMotion ? .easeOut(duration: 0.12) : nil) {
                    didRevealContent = true
                }
            }
            .task(id: workflowJump ?? reveal) {
                let jumping = workflowJump != nil
                guard jumping || (!workspaceKeyboard && (section != .overview || reveal != nil)) else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                let target = workflowBeforeSummary ? .overview : (jumping ? .workflow : section)
                proxy.scrollTo(target, anchor: target == .delivery ? .center : .top)
            }
        }
        .background {
            if theme.current.visualStyle != .ambient { theme.current.cardFill }
        }
    }

    private func header(showWorkflow: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(item.id).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
                Text(item.displayTitle).dboardHeading(size: theme.current.visualStyle == .paper ? 18 : 15).lineLimit(2)
                    .help(item.displayTitle)
                Spacer(minLength: 4)
                StatusPill(status: item.status, onTap: {}, onSelect: {
                    vm.cycleToStatus(item.id, target: $0, keepWorkspace: workspaceKeyboard)
                }, detail: item.demandPhase?.displayName, canComplete: vm.canRequestAcceptance(for: item))
                if let detach {
                    Button(action: detach) { Image(systemName: "macwindow") }
                        .demandButtonStyle(.plain).help("独立打开").accessibilityLabel("独立打开")
                        .accessibilityIdentifier("workspace-detach-demand")
                }
                if let close {
                    Button(action: close) { Image(systemName: "xmark") }
                        .demandButtonStyle(.plain).help("关闭详情").accessibilityLabel("关闭详情")
                }
            }
            let action = Self.headerAction(for: item)
            if item.deadlineLabel != nil || action != nil {
                HStack(spacing: 8) {
                    if let deadline = item.deadlineLabel {
                        Text(deadline).dboardFont(size: 11).monospacedDigit()
                            .foregroundStyle(item.isUrgent ? Color.red : Color.secondary)
                    }
                    Spacer(minLength: 4)
                    if let action {
                        Button(action: showWorkflow) {
                            Label(action.title, systemImage: "arrow.down")
                                .dboardFont(size: 12, weight: .medium)
                        }
                        .demandButtonStyle(WorkspaceActionStyle())
                        .workspaceKeyboardControl("workspace-detail-action-" + item.id, enabled: workspaceKeyboard)
                        .accessibilityIdentifier("workspace-detail-action-" + item.id)
                    }
                }
            }
        }
        .padding(.horizontal, theme.current.visualStyle == .paper ? 28 : 20)
        .padding(.top, theme.current.visualStyle == .paper ? 20 : 14).padding(.bottom, 9)
        .background {
            if theme.current.visualStyle != .ambient {
                theme.current.visualStyle == .studio ? theme.current.background : theme.current.cardFill
            }
        }
        .accessibilityIdentifier("workspace-detail-header-" + item.id)
    }
}

struct OverviewDemandSection: View {
    @EnvironmentObject var vm: DBoardViewModel
    var openDemand: ((DItem) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                NewItemRow(embedded: true)
                Button { vm.showDemands() } label: {
                    HStack(spacing: 4) {
                        Text("查看全部")
                        Image(systemName: "arrow.up.right").dboardFont(size: 10)
                    }
                }.demandButtonStyle(WorkspaceActionStyle()).demandKeyboardID("overview-all-demands")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 20).padding(.bottom, 12)
            DemandMatrixView(items: vm.items, onOpen: openDemand)
        }
    }
}
