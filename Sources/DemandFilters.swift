import SwiftUI

enum DemandFilter: String, CaseIterable, Identifiable {
    case all = "全部", urgent = "紧急", inProgress = "进行中", pending = "待开始", suspended = "挂起", completed = "已完成", incidents = "线上排查"
    var id: String { rawValue }
    func includes(_ item: DItem) -> Bool {
        switch self {
        case .incidents: return item.isIncident
        case .all: return true
        case .urgent: return item.isUrgent
        case .inProgress: return item.status == .inProgress
        case .pending: return item.status == .pending
        case .suspended: return item.status == .suspended
        case .completed: return item.status == .completed
        }
    }
}

extension DBoardViewModel {
    var filteredItems: [DItem] {
        items.filter { demandFilter.includes($0) && DemandSearch.matches($0, query: demandQuery) }
    }

    var isDefaultDemandList: Bool { demandFilter == .all && demandQuery.trimmed.isEmpty }

    var visibleOpenDemands: [DItem] {
        let isDefault = isDefaultDemandList
        let matches = filteredItems.filter { isDefault ? $0.status == .inProgress : $0.status != .completed }
        let now = Date()
        let dated: [(item: DItem, updated: Date)] = matches.map { item in
            let activity = DemandDates.recordedActivity(item, on: now)
            let plan = DemandDates.timestamp(item.technicalPlan?.updatedAt)
            let change = item.changes.map(\.createdAt).max()
            let updated = [activity, plan, change].compactMap { $0 }.max()
            return (item, updated ?? .distantPast)
        }
        return dated.sorted { $0.updated > $1.updated }.map(\.item)
    }

    var filteredArchiveRecords: [ArchivedDemand] {
        DemandArchiveCatalog.visible(demandArchives.records, active: items, filter: demandFilter, query: demandQuery)
    }

    var filteredDemandCount: Int { filteredItems.count + filteredArchiveRecords.count }
    var knownDemandCount: Int { Set(items.map(\.id) + demandArchives.records.map { $0.item.id }).count }

    func showDemands(_ filter: DemandFilter = .all) {
        if [.all, .completed, .incidents].contains(filter) { demandArchives.loadLocalIfNeeded() }
        workspacePage = .demands
        demandFilter = filter; demandQuery = ""; selectedID = nil
        workspaceOffsets[.demands] = nil
    }

    func closeDemandSearch() {
        demandSearchRequest = nil
        demandQuery = ""
        demandFilter = .all
    }
}

struct DemandFilterBar: View {
    @EnvironmentObject var vm: DBoardViewModel
    let focusRequest: UUID
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").dboardFont(size: 12).foregroundStyle(.secondary)
                TextField("搜索需求、项目或进度", text: $vm.demandQuery)
                    .dboardFont(size: 12).textFieldStyle(.plain).accessibilityLabel("搜索本地需求")
                    .focused($searchFocused)
                if !vm.demandQuery.isEmpty {
                    Button { vm.demandQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }.buttonStyle(DBoardPlainButtonStyle()).accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 10).frame(height: 34)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
            Picker("需求筛选", selection: $vm.demandFilter) {
                ForEach(DemandFilter.allCases) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 104).controlSize(.regular)
            if vm.demandFilter != .all {
                Button { vm.demandFilter = .all; vm.demandQuery = "" } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle").dboardFont(size: 14)
                }.buttonStyle(DBoardPlainButtonStyle()).foregroundStyle(.secondary).accessibilityLabel("清除筛选")
            }
            Button { vm.closeDemandSearch() } label: {
                Image(systemName: "xmark").dboardFont(size: 12)
            }.buttonStyle(DBoardPlainButtonStyle()).foregroundStyle(.secondary)
                .accessibilityLabel("关闭搜索").help("关闭搜索（Esc）")
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 12)
        .task(id: focusRequest) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            searchFocused = true
        }
    }
}

struct DemandContextView: View {
    @EnvironmentObject var vm: DBoardViewModel
    let item: DItem
    @State private var expanded: Bool

    init(item: DItem, initiallyExpanded: Bool = false) {
        self.item = item
        _expanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        if let link = item.reqFlow {
            // 正式编号、状态和打开入口已在卡片头部展示，这里只补充来源时间与工程声明
            VStack(alignment: .leading, spacing: expanded ? 12 : 0) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .dboardFont(size: 10, weight: .semibold).foregroundStyle(.secondary)
                        Text("需求上下文").dboardFont(size: 13, weight: .semibold)
                        Spacer()
                        if expanded, let date = vm.reqFlow.cache?.prdGenerated {
                            Text("ReqFlow 快照 \(date)").dboardFont(size: 11).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DBoardPlainButtonStyle())
                .accessibilityLabel(expanded ? "收起需求上下文" : "展开需求上下文")
                .accessibilityIdentifier("demand-context-" + item.id)
                if expanded {
                    if !vm.reqFlow.prdItems.contains(where: { $0.id == link.id }) {
                        Text("当前快照没有该正式需求，个人状态不会被覆盖")
                            .dboardFont(size: 11).foregroundStyle(.secondary)
                    }
                    DevelopmentProjectsView(snapshot: vm.reqFlow.developmentProjectSnapshots[link.id],
                        loading: vm.reqFlow.deliverableLoading.contains(link.id),
                        error: vm.reqFlow.deliverableReadErrors[link.id],
                        refresh: { vm.reqFlow.loadDeliverableStatus(reqId: link.id, force: true) })
                    DemandDeliveryAction(item: item, coordinator: vm.deliveryCoordinator)
                        .id(item.id + "-" + String(link.id))
                        .id(WorkspaceDemandSection.delivery)
                    Text("仅展示开发交付的工程声明；工程不等于发布应用")
                        .dboardFont(size: 11).foregroundStyle(.secondary)
                }
            }
            .padding(12).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
