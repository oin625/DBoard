import SwiftUI

enum DemandSearch {
    static func matches(_ item: DItem, query: String) -> Bool {
        let trimmed = query.trimmed
        guard !trimmed.isEmpty else { return true }
        let terms = trimmed.lowercased().split(whereSeparator: \.isWhitespace)
        let text = ([item.id, item.project, item.displayTitle, item.title, item.branch ?? "", item.reqFlow?.no ?? "", item.kind.rawValue]
            + item.milestones.map { $0.fullContent }).joined(separator: " ").lowercased()
        return terms.allSatisfy { text.contains($0) }
    }
}

enum DemandArchiveCatalog {
    static func visible(_ records: [ArchivedDemand], active: [DItem], filter: DemandFilter, query: String) -> [ArchivedDemand] {
        guard [.all, .completed, .incidents].contains(filter) else { return [] }
        let current = Set(active.map(\.id))
        var seen = Set<String>()
        return records.filter { record in
            // Current data wins over historical snapshots after restoring a completed demand.
            guard !current.contains(record.item.id), seen.insert(record.id).inserted else { return false }
            return filter.includes(record.item) && DemandSearch.matches(record.item, query: query)
        }
    }
}


struct CompletedDemandEntry: Identifiable {
    let item: DItem
    let archive: ArchivedDemand?
    var id: String { item.id }
    var selectionID: String { archive?.id ?? item.id }
    var completionStamp: String? { item.incidentClosure?.closed_at ?? archive?.completedDate }
    var completionDay: String? { completionStamp.map { String($0.prefix(10)) } }
}

enum DemandCompletedCatalog {
    static func entries(current: [DItem], archived: [ArchivedDemand]) -> [CompletedDemandEntry] {
        let currentIDs = Set(current.map(\.id))
        var seen = Set<String>()
        let currentEntries = current.filter { $0.status == .completed && seen.insert($0.id).inserted }
            .map { CompletedDemandEntry(item: $0, archive: nil) }
        let archiveEntries = archived.filter {
            $0.item.status == .completed && !currentIDs.contains($0.item.id) && seen.insert($0.id).inserted
        }.map { CompletedDemandEntry(item: $0.item, archive: $0) }
        return (currentEntries + archiveEntries).enumerated().sorted { left, right in
            let lhs = left.element.completionStamp ?? "", rhs = right.element.completionStamp ?? ""
            return lhs == rhs ? left.offset < right.offset : lhs > rhs
        }.map(\.element)
    }
}

struct DemandSectionHeading: View {
    let title: String
    let icon: String
    let count: Int
    var expanded: Bool? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 18)
            Text(title).frame(minWidth: 45, alignment: .leading)
            Text("\(count)").dboardFont(size: 12).monospacedDigit()
                .foregroundStyle(.secondary).frame(minWidth: 16, alignment: .trailing)
            if let expanded {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .dboardFont(size: 10).foregroundStyle(.secondary).frame(width: 12)
            }
        }
        .dboardFont(size: 15, weight: .semibold)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minHeight: 28)
        .contentShape(Rectangle())
    }
}

struct DemandListView: View {
    @EnvironmentObject var vm: DBoardViewModel
    @EnvironmentObject private var theme: ThemeManager
    @ObservedObject var store: DemandArchiveStore
    var openDemand: ((DItem) -> Void)? = nil
    var openCompleted: ((CompletedDemandEntry) -> Void)? = nil
    var workspaceKeyboard = false
    @State private var suspendedExpanded = false

    var body: some View {
        let open = vm.visibleOpenDemands
        let completed = vm.filteredItems.filter { $0.status == .completed }
        let archives = vm.filteredArchiveRecords
        let isDefault = vm.isDefaultDemandList
        let inProgressExpanded = vm.workspaceInProgressExpanded
        let paused = vm.filteredItems.filter { $0.status == .suspended }
        let count = vm.filteredDemandCount
        let showCompleted = !completed.isEmpty || !archives.isEmpty || (isDefault && count > 0)

        if let request = vm.demandSearchRequest {
            DemandFilterBar(focusRequest: request)
        }
        NewItemRow(embedded: true)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 20).padding(.bottom, 10)
            .padding(.top, vm.demandSearchRequest == nil ? 16 : 0)
        HStack {
            if isDefault && count > 0 {
                Button { vm.workspaceInProgressExpanded.toggle() } label: {
                    DemandSectionHeading(title: "进行中", icon: "circle.lefthalf.filled", count: open.count,
                                         expanded: inProgressExpanded)
                }.demandButtonStyle(.plain).disabled(open.isEmpty)
                    .accessibilityLabel("\(inProgressExpanded ? "收起" : "展开")进行中，\(open.count)项")
                    .accessibilityIdentifier("in-progress-section-toggle").demandKeyboardID("in-progress-section-toggle")
            } else {
                Text("\(vm.demandFilter.rawValue) · \(count) 项")
                    .dboardFont(size: 11).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button("排查经验", systemImage: "books.vertical") { vm.showingKnowledge = true }
                .dboardFont(size: 11).buttonStyle(DBoardPlainButtonStyle()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.bottom, 8)
        .onChange(of: isDefault) { _, isDefault in
            if isDefault { vm.workspaceInProgressExpanded = true }
        }
        if count == 0 {
            EmptyWorkspaceState(icon: "magnifyingglass",
                title: vm.knownDemandCount == 0 ? "还没有需求" : "没有符合筛选的需求",
                detail: vm.knownDemandCount == 0 ? "点上方「新增需求」开始记录。" : "已完成的需求也可在这里搜索，可清除筛选后查看。",
                actionTitle: vm.knownDemandCount == 0 ? nil : "查看全部", action: { vm.showDemands() })
        } else {
            if !isDefault || inProgressExpanded {
                demandRows(open).padding(.horizontal, 4)
            }
            if isDefault && !paused.isEmpty {
                Button { suspendedExpanded.toggle() } label: {
                    DemandSectionHeading(title: "挂起", icon: "pause.circle", count: paused.count,
                                         expanded: suspendedExpanded)
                }.demandButtonStyle(.plain)
                    .accessibilityLabel("\(suspendedExpanded ? "收起" : "展开")挂起需求，\(paused.count) 项")
                    .accessibilityIdentifier("suspended-section-toggle").demandKeyboardID("suspended-section-toggle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.bottom, 8)
                if suspendedExpanded {
                    demandRows(paused).padding(.horizontal, 4)
                }
            }
            if showCompleted {
                DemandArchiveSection(store: store, filteredRecords: archives,
                                     currentItems: completed, embedded: true, collapsible: vm.demandFilter != .completed,
                                     openCompleted: openCompleted, headerLeadingInset: 4)
            }
        }
        if !showCompleted, let error = store.error, [.all, .completed].contains(vm.demandFilter) {
            Label(error, systemImage: "exclamationmark.triangle")
                .dboardFont(size: 11).foregroundStyle(.orange).padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private func demandRows(_ items: [DItem]) -> some View {
        if openDemand != nil {
            // Compact rows keep exact positions for keyboard navigation and scroll restoration.
            VStack(spacing: theme.current.rowSpacing) {
                ForEach(items, id: \.id) { item in demandRow(item).id(item.id) }
            }
        } else {
            // Sidebar resizing must not build offscreen detail cards when crossing into inline layout.
            LazyVStack(spacing: theme.current.rowSpacing) {
                ForEach(items, id: \.id) { item in demandRow(item).id(item.id) }
            }
        }
    }

    @ViewBuilder
    private func demandRow(_ item: DItem) -> some View {
        if let openDemand {
            WorkspaceDemandRow(item: item, detail: item.demandStatusLabel) { openDemand(item) }
                .accessibilityIdentifier("workspace-demand-open-" + item.id)
                .workspaceKeyboardControl("workspace-demand-open-" + item.id, enabled: workspaceKeyboard)
                .contextMenu {
                    Button("独立打开", systemImage: "macwindow") {
                        vm.openWorkspaceDemandWindow(item)
                    }
                }
                .padding(.horizontal, 16)
        } else {
            ItemCardView(item: item, appearDelay: 0, workspaceKeyboard: workspaceKeyboard)
        }
    }
}
