import SwiftUI
import AppKit

enum WorkspaceDemandQueue {
    static func action(for item: DItem) -> String? {
        guard item.status == .inProgress else { return nil }
        switch item.demandPhase {
        case .waitingAcceptance: return "确认验收"
        case .changeReview: return "核对追加变更"
        case .integrating: return "继续联调"
        default: return nil
        }
    }

    static func waiting(in items: [DItem]) -> [DItem] {
        items.filter { action(for: $0) != nil }.sorted { $0.priority < $1.priority }
    }

    static func recent(in items: [DItem], ids: [String]) -> [DItem] {
        let active = Dictionary(items.filter { $0.status != .completed }.map { ($0.id, $0) },
                                uniquingKeysWith: { first, _ in first })
        return ids.compactMap { active[$0] }
    }
}

struct WorkspaceOverview: View {
    @EnvironmentObject var vm: DBoardViewModel
    @ObservedObject private var recents = DemandQuickOpenRecents.shared
    @State private var showingAllWaiting = false
    var openDemand: ((DItem) -> Void)? = nil

    var body: some View {
        VStack(spacing: 18) {
            workspaceQueue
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
            OverviewDemandSection(openDemand: openDemand)
            CockpitSection()
            TodaySection(compactWhenEmpty: true)
        }
        .padding(.top, 18).padding(.bottom, 20)
    }

    private var workspaceQueue: some View {
        let waiting = WorkspaceDemandQueue.waiting(in: vm.items)
        let waitingIDs = Set(waiting.map(\.id))
        let recent = WorkspaceDemandQueue.recent(in: vm.items, ids: recents.ids)
            .filter { !waitingIDs.contains($0.id) }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("待我处理").dboardFont(size: 15, weight: .semibold)
                if waiting.isEmpty {
                    Text("暂无待核验、联调或验收的需求")
                        .dboardFont(size: 12).foregroundStyle(.secondary)
                }
                ForEach(waiting.prefix(showingAllWaiting ? waiting.count : 4), id: \.id) { item in
                    WorkspaceDemandRow(item: item, detail: WorkspaceDemandQueue.action(for: item) ?? item.demandStatusLabel) {
                        open(item)
                    }
                }
                if waiting.count > 4 {
                    Button(showingAllWaiting ? "收起" : "展开其余 \(waiting.count - 4) 条") {
                        showingAllWaiting.toggle()
                    }
                    .demandButtonStyle(.plain).dboardFont(size: 12)
                }
            }
            if !recent.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    Text("继续上次").dboardFont(size: 15, weight: .semibold)
                    ForEach(recent.prefix(3), id: \.id) { item in
                        WorkspaceDemandRow(item: item, detail: item.demandStatusLabel) { open(item) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).workspaceSurface().padding(.horizontal, 20)
    }

    private func open(_ item: DItem) {
        if let openDemand { openDemand(item) }
        else { vm.openDemandEditor(.inspect, item: item) }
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
    let item: DItem
    let detail: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Circle().fill(item.priority.color).frame(width: 5, height: 5).accessibilityHidden(true)
                Text(item.id).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTitle).dboardFont(size: 13, weight: .medium).lineLimit(2)
                    Text(detail).dboardFont(size: 11).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").dboardFont(size: 10).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(vm.selectedID == item.id ? Color.accentColor.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .demandButtonStyle(.plain)
    }
}

struct WorkspaceDemandDetail: View {
    @EnvironmentObject private var vm: DBoardViewModel

    var body: some View {
        Group {
            if let id = vm.selectedID, let item = vm.items.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(item.id).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                        Spacer()
                        Button("独立打开", systemImage: "macwindow") { vm.openDemandEditor(.inspect, item: item) }
                            .demandButtonStyle(.plain)
                        Button { vm.selectedID = nil } label: { Image(systemName: "xmark") }
                            .demandButtonStyle(.plain).accessibilityLabel("清除需求选中")
                    }.padding(.horizontal, 20).padding(.vertical, 12)
                    Divider()
                    ScrollView {
                        ItemCardView(item: item, isolatedExpansion: true, prioritizesWorkflow: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.id(item.id)
                }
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
