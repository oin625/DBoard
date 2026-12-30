import SwiftUI
import AppKit

struct SkillsBoardView: View {
    @EnvironmentObject var vm: SkillsViewModel
    @EnvironmentObject var theme: ThemeManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var refreshOnAppear = true
    var popoverMode = false
    var initialSelection: String? = nil
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @State private var searchRequest: UUID?
    @State private var showMap = true
    @State private var boardTab: BoardTab = .skills
    @StateObject private var envVM = AgentEnvViewModel()
    @State private var environmentLoaded = false
    @State private var showNewCategory = false
    @State private var newCategoryName = ""
    @State private var renameCategory: String?
    @State private var renameText = ""

    enum BoardTab: String, CaseIterable {
        case skills = "技能库", mcp = "MCP", hooks = "Hooks", agents = "Agents", memory = "Context"

        var isEnvironment: Bool { self != .skills }
    }

    private var selected: SkillItem? { vm.items.first { $0.id == vm.selectionID } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if boardTab == .skills {
                if popoverMode {
                    skillListPane
                } else {
                    ZStack {
                        SkillRelationshipMap(isActive: showMap)
                            .opacity(showMap ? 1 : 0)
                            .allowsHitTesting(showMap)
                            .accessibilityHidden(!showMap)
                            .disabled(!showMap)
                        skillListPane
                            .opacity(showMap ? 0 : 1)
                            .allowsHitTesting(!showMap)
                            .accessibilityHidden(showMap)
                            .disabled(showMap)
                    }
                }
            } else {
                environmentPage.padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.current.cardFill)
            }
        }
        .frame(minWidth: popoverMode ? 0 : 760, minHeight: popoverMode ? 0 : 540)
        .background { DemandCanvasBackground() }
        .dboardThemeAccent()
        .transaction { if reduceMotion { $0.animation = nil } }
        .overlay(alignment: .top) {
            if !popoverMode {
                SkillHeaderDragArea().frame(height: 16)
                    .padding(.horizontal, 24).padding(.top, 2)
            }
        }
        .overlay(alignment: .bottom) {
            if !vm.actionMsg.isEmpty {
                Text(vm.actionMsg).dboardFont(size: 12)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .foregroundStyle(theme.current.textPrimary)
                    .background(theme.current.cardFill, in: Capsule())
                    .shadow(color: theme.current.shadow.opacity(0.12), radius: 10, y: 3)
                    .padding(16).allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .task(id: vm.actionMsg) {
            let message = vm.actionMsg
            guard !message.isEmpty else { return }
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
            if vm.actionMsg == message { withAnimation { vm.actionMsg = "" } }
        }
        .onAppear {
            if let initialSelection { vm.selectionID = initialSelection; showMap = false }
            guard refreshOnAppear else { return }
            vm.loadOverrides()
            vm.refreshIfNeeded()
        }
        .pageSearchKeys(enabled: boardTab == .skills && (popoverMode || !showMap) && !showNewCategory && renameCategory == nil,
                        routedByWindow: popoverMode, isOpen: showsSkillSearch,
                        open: { searchRequest = UUID() }, close: closeSearch)
        .onChange(of: showMap) { _, map in if map { closeSearch() } }
        .onChange(of: boardTab) { _, tab in
            if tab != .skills { closeSearch() }
            if tab.isEnvironment && !environmentLoaded && refreshOnAppear {
                environmentLoaded = true
                envVM.scan()
            }
        }
        .onChange(of: vm.selectionID == nil ? nil : vm.matchedItems.map(\.id)) { _, identities in
            if let selected = vm.selectionID, let identities, !identities.contains(selected) { vm.selectionID = nil }
        }
        .onExitCommand {
            if vm.selectionID != nil { vm.selectionID = nil; listFocused = true }
            else if !vm.search.isEmpty { vm.search = "" }
            else if !showMap && !popoverMode { showMap = true }
            else if !popoverMode { NSApp.keyWindow?.performClose(nil) }
        }
        .alert("新建分类", isPresented: $showNewCategory) {
            TextField("分类名称", text: $newCategoryName)
            Button("创建") { vm.addCategory(newCategoryName); newCategoryName = "" }
            Button("取消", role: .cancel) {}
        }
        .alert("重命名分类", isPresented: Binding(
            get: { renameCategory != nil }, set: { if !$0 { renameCategory = nil } })) {
            TextField("分类名称", text: $renameText)
            Button("保存") {
                if let renameCategory { vm.renameCategory(renameCategory, to: renameText) }
                renameCategory = nil
            }
            Button("取消", role: .cancel) { renameCategory = nil }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { boardTab = .skills }
            } label: {
                Text("Skills").dboardFont(size: 22, weight: .semibold)
                    .foregroundStyle(theme.current.textPrimary)
                    .padding(.vertical, 6)
            }.buttonStyle(DBoardPlainButtonStyle())
            if boardTab != .skills {
                Text("/  " + boardTab.rawValue).dboardFont(size: 14)
                    .foregroundStyle(theme.current.textSecondary)
            }
            Spacer()
            if boardTab == .skills && !popoverMode {
                browsingTabs
            }
            Menu {
                ForEach(BoardTab.allCases.filter(\.isEnvironment), id: \.self) { tab in
                    Button(tab.rawValue) { withAnimation { boardTab = tab } }
                }
            } label: {
                Label("环境", systemImage: "slider.horizontal.3").dboardFont(size: 12)
            }.menuStyle(.borderlessButton).fixedSize()
            Button {
                if boardTab == .skills { vm.scan() } else { envVM.scan() }
            } label: {
                HStack(spacing: 5) {
                    if vm.loading || envVM.loading { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise") }
                    Text("刷新")
                }.dboardFont(size: 12).padding(.horizontal, 10).padding(.vertical, 8)
                    .contentShape(Rectangle())
            }.buttonStyle(DBoardPlainButtonStyle()).disabled(vm.loading || envVM.loading)
            if popoverMode {
                TearOffButton(key: "SkillsBoard")
            } else {
                Group {
                    WorkspacePinButton(id: "skills")
                    DBoardSettingsButton()
                    Button { NSApp.keyWindow?.performClose(nil) } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("关闭 Skills 面板")
                }
                .buttonStyle(SkillWindowControlStyle())
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 10)
        .tearOffHandle("SkillsBoard", enabled: popoverMode)
    }

    private var browsingTabs: some View {
        HStack(spacing: 4) {
            ForEach([true, false], id: \.self) { map in
                let isSelected = showMap == map
                Button {
                    if map {
                        searchFocused = false
                        listFocused = false
                    }
                    showMap = map
                } label: {
                    Text(map ? "关系图" : "技能列表")
                        .dboardFont(size: 12, weight: isSelected ? .semibold : .regular)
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
                .accessibilityIdentifier(map ? "skills-browse-map" : "skills-browse-list")
            }
        }
        .fixedSize()
    }

    private var skillListPane: some View {
        HStack(alignment: .top, spacing: 0) {
            if !popoverMode { sidebar.frame(width: 180) }
            if popoverMode, let selected {
                SkillLibraryDetail(item: selected, close: { vm.selectionID = nil }).id(selected.id)
            } else {
                library
                Group {
                    if (popoverMode || !showMap), let selected {
                        SkillLibraryDetail(item: selected, close: { vm.selectionID = nil; listFocused = true })
                            .id(selected.id)
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "doc.text.magnifyingglass").font(.system(size: 28))
                            Text("选择技能查看用途与来源").font(.callout)
                        }.foregroundStyle(theme.current.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.frame(width: 300)
            }
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                sideButton("公共库", icon: "square.stack.3d.up", count: vm.publicItems.count,
                    selected: !vm.showAssetLibrary && vm.libraryScope == "公共库") {
                        vm.selectLibrary("公共库")
                    }
                Text("Agent 独立技能").dboardFont(size: 11, weight: .medium)
                    .foregroundStyle(theme.current.textSecondary).padding(.horizontal, 10).padding(.top, 14)
                ForEach(SkillsViewModel.agentOrder, id: \.self) { agent in
                    sideButton(agent, icon: "terminal", count: vm.libraryItems(for: agent).count,
                        selected: !vm.showAssetLibrary && vm.libraryScope == agent) {
                            vm.selectLibrary(agent)
                        }
                }
                sideButton("留存与兼容", icon: "archivebox", count: vm.assetItems.count,
                    selected: vm.showAssetLibrary) {
                        vm.selectLibrary("留存与兼容")
                    }
            }.padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 20)
        }
    }

    private func sideButton(_ title: String, icon: String?, count: Int, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            HStack(spacing: 9) {
                if let icon { Image(systemName: icon).frame(width: 17) }
                Text(title).lineLimit(1)
                Spacer(minLength: 2)
                Text("\(count)").dboardFont(size: 11).monospacedDigit()
                    .foregroundStyle(theme.current.textSecondary)
            }.dboardFont(size: 12, weight: selected ? .semibold : .regular)
                .foregroundStyle(selected ? theme.current.accentPrimary : theme.current.textPrimary)
                .padding(.horizontal, 11).frame(height: 38)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 6).fill(theme.current.accentPrimary.opacity(0.10))
                    }
                }.contentShape(Rectangle())
        }.buttonStyle(DBoardPlainButtonStyle())
    }

    private var library: some View {
        let matches = vm.matchedItems
        let groups = vm.filteredGroups(from: matches)
        let visibleCount = groups.reduce(0) { $0 + $1.items.count }
        return VStack(alignment: .leading, spacing: 14) {
            filters
            HStack {
                Text(vm.scopeTitle)
                    .dboardFont(size: 14, weight: .semibold)
                Text("\(matches.count)").dboardFont(size: 12)
                    .foregroundStyle(theme.current.textSecondary)
                Spacer()
            }.foregroundStyle(theme.current.textPrimary)
            if !vm.showAssetLibrary {
                Text(vm.libraryScope == "公共库" ? "统一维护 · Qwen 通过共享目录发现；CloudCLI 在 Herdr 新会话传入索引" : "独立目录与插件中的技能；公共技能不重复计数，文件存在不代表会话已加载")
                    .dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollViewReader { scroll in
            List {
                if groups.isEmpty {
                    VStack(spacing: 10) {
                        if vm.loading { ProgressView(); Text("正在读取本地技能") }
                        else {
                            Image(systemName: vm.favoritesOnly ? "star" : "square.grid.2x2").dboardFont(size: 28)
                            Text(vm.favoritesOnly ? "把常用技能点亮星标，放在这里" : (vm.items.isEmpty ? "没有找到本地技能" : "没有符合筛选的技能"))
                                .dboardFont(size: 12)
                            if !vm.search.isEmpty || vm.categoryFilter != "全部" || vm.sourceFilter != "全部来源" {
                                Button("清除筛选") { vm.clearFilters() }
                            }
                        }
                    }.foregroundStyle(theme.current.textSecondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    ForEach(groups) { group in
                        Section {
                            if !vm.isCategoryCollapsed(group.category) {
                            ForEach(group.items) { item in
                                card(item).id(item.id)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                                    .listRowBackground(Color.clear)
                            }
                            }
                        } header: {
                            Button { vm.toggleCategory(group.category) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: vm.isCategoryCollapsed(group.category) ? "chevron.right" : "chevron.down").dboardFont(size: 10)
                                Text(group.category).dboardFont(size: 12, weight: .semibold)
                                Text("\(group.total)").dboardFont(size: 11).monospacedDigit()
                                Spacer()
                            }.foregroundStyle(theme.current.textSecondary)
                                .padding(.top, 12).padding(.bottom, 6)
                                .textCase(nil).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityLabel(group.category + (vm.isCategoryCollapsed(group.category) ? "，展开分类" : "，收起分类"))
                        }
                    }
                    if visibleCount < matches.count {
                        Button("显示更多（\(visibleCount) / \(matches.count)）") { vm.loadMoreAssets() }
                            .dboardFont(size: 12).padding(12)
                    }
                }
            }.listStyle(.plain).scrollContentBackground(.hidden).focused($listFocused)
                .onMoveCommand { direction in
                    if direction == .up { vm.moveSelection(by: -1) }
                    else if direction == .down { vm.moveSelection(by: 1) }
                }
                .onChange(of: vm.selectionID) { _, id in
                    if let id { scroll.scrollTo(id) }
                }
            }
        }.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // Restored per-library queries must remain visible rather than silently filtering the list.
    private var showsSkillSearch: Bool { searchRequest != nil || !vm.search.isEmpty }

    private func closeSearch() {
        guard showsSkillSearch else { return }
        searchFocused = false
        vm.search = ""
        searchRequest = nil
    }

    private var filters: some View {
        VStack(spacing: 10) {
            if showsSkillSearch {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(theme.current.textSecondary)
                    TextField("查找技能、用途", text: $vm.search).textFieldStyle(.plain).dboardFont(size: 13)
                        .pageSearchFocus($searchFocused, request: searchRequest)
                        .onSubmit { vm.selectionID = vm.filtered.first?.id; listFocused = true }
                    PageSearchCloseButton(close: closeSearch)
                }.padding(.horizontal, 12).frame(height: 40)
                    .background(theme.current.cardFill, in: RoundedRectangle(cornerRadius: 11))
                    .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(theme.current.separator.opacity(0.5), lineWidth: 1) }
            }
            HStack(spacing: 12) {
                if popoverMode {
                    Menu {
                        Button("公共库") { vm.selectLibrary("公共库") }
                        ForEach(SkillsViewModel.agentOrder, id: \.self) { agent in
                            Button(agent + " 独立技能") { vm.selectLibrary(agent) }
                        }
                        Button("留存与兼容") { vm.selectLibrary("留存与兼容") }
                    } label: { Text(vm.scopeTitle).dboardFont(size: 11) }
                        .menuStyle(.borderlessButton).fixedSize()
                }
                Menu {
                    ForEach(vm.categories, id: \.0) { category in
                        Button {
                            vm.categoryFilter = category.0; vm.assetLimit = 40
                        } label: {
                            if vm.categoryFilter == category.0 {
                                Label("\(category.0)（\(category.1)）", systemImage: "checkmark")
                            } else { Text("\(category.0)（\(category.1)）") }
                        }
                    }
                    Divider()
                    Button("新建分类…") { newCategoryName = ""; showNewCategory = true }
                    Menu("管理分类") {
                        ForEach(vm.categories.filter { $0.0 != "全部" }, id: \.0) { category in
                            Menu(category.0) {
                                Button("重命名…") { renameCategory = category.0; renameText = category.0 }
                                Button("移除分类") { vm.deleteCategory(category.0); vm.categoryFilter = "全部" }
                            }
                        }
                    }
                } label: {
                    Label(vm.categoryFilter == "全部" ? "全部分类" : vm.categoryFilter, systemImage: "line.3.horizontal.decrease")
                        .dboardFont(size: 11)
                }.menuStyle(.borderlessButton).fixedSize()
                Button {
                    vm.favoritesOnly.toggle(); vm.assetLimit = 40
                } label: {
                    Label("仅常用", systemImage: vm.favoritesOnly ? "star.fill" : "star")
                        .dboardFont(size: 11)
                }.buttonStyle(.bordered)
                    .tint(vm.favoritesOnly ? theme.current.accentPrimary : nil)
                    .accessibilityValue(vm.favoritesOnly ? "已开启" : "已关闭")
                Spacer()
                if vm.libraryScope != "公共库" && vm.sourceOptions.count > 2 {
                    Menu {
                        ForEach(vm.sourceOptions, id: \.self) { source in
                            Button(source) { vm.sourceFilter = source; vm.assetLimit = 40 }
                        }
                    } label: { Text(vm.sourceFilter).dboardFont(size: 11) }
                        .menuStyle(.borderlessButton).fixedSize()
                }
            }
        }
    }

    private func card(_ item: SkillItem) -> some View {
        let isSelected = vm.selectionID == item.id
        return Button {
            vm.selectionID = item.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(item.displayName).dboardFont(size: 13, weight: .semibold)
                    .foregroundStyle(theme.current.textPrimary).lineLimit(1)
                    .truncationMode(.tail).padding(.trailing, 46)
                Text(vm.note(for: item).isEmpty ? (item.libraryDescription.isEmpty ? "暂无用途说明" : item.libraryDescription) : vm.note(for: item))
                    .dboardFont(size: 12).lineSpacing(3)
                    .foregroundStyle(theme.current.textSecondary).lineLimit(2).padding(.trailing, 24)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                SkillUsageBadges(item: item, agent: ["公共库", "全部技能", "留存与兼容"].contains(vm.libraryScope) ? nil : vm.libraryScope)
            }.padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                .background(isSelected ? theme.current.accentPrimary.opacity(0.09) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isSelected ? theme.current.accentPrimary.opacity(0.35) : Color.clear, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(DBoardPlainButtonStyle())
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 0) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill").dboardFont(size: 12)
                        .foregroundStyle(theme.current.accentPrimary).accessibilityHidden(true)
                }
                Button { vm.toggleFavorite(item) } label: {
                    Image(systemName: vm.favorites.contains(item.id) ? "star.fill" : "star")
                        .dboardFont(size: 12)
                        .foregroundStyle(vm.favorites.contains(item.id) ? theme.current.accentPrimary : theme.current.textSecondary)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }.buttonStyle(DBoardPlainButtonStyle()).padding(5)
                    .accessibilityLabel(vm.favorites.contains(item.id) ? "取消常用" : "设为常用")
                }
            }
            .contextMenu {
                Button(vm.favorites.contains(item.id) ? "取消常用" : "设为常用") { vm.toggleFavorite(item) }
                Button("复制调用") { vm.copyInvocation(item) }
                if item.remoteMachine == nil {
                    Button("打开 SKILL.md") { vm.openSkillMD(item) }
                    Button("在 Finder 中查看") { vm.revealInFinder(item) }
                }
                Menu("移入分类") {
                    ForEach(vm.assignableCategories, id: \.self) { category in
                        Button(category) { vm.assign(item, to: category) }
                    }
                }
            }
    }

    @ViewBuilder private var environmentPage: some View {
        switch boardTab {
        case .skills: EmptyView()
        case .mcp: McpBoardView(env: envVM)
        case .hooks: HooksBoardView(env: envVM)
        case .agents: AgentsBoardView(env: envVM)
        case .memory: MemoryBoardView(env: envVM, routesSearchByWindow: popoverMode)
        }
    }
}

private struct SkillHeaderDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DemandWindowDragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct SkillWindowControlStyle: ButtonStyle {
    @EnvironmentObject private var theme: ThemeManager
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.dboardFont(size: 12)
            .foregroundStyle(theme.current.textSecondary)
            .dboardClickTarget()
            .background(theme.current.accentPrimary.opacity(configuration.isPressed ? 0.12 : 0),
                        in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
    }
}

struct SkillLibraryDetail: View {
    let item: SkillItem
    let close: () -> Void
    @EnvironmentObject private var vm: SkillsViewModel
    @EnvironmentObject private var theme: ThemeManager
    @State private var selectedPath = ""
    @State private var document = ""
    @State private var documentError = ""
    @State private var reading = false
    @State private var editingNote = false
    @State private var noteDraft = ""
    @State private var showDocument = false
    @State private var showFullDescription = false
    @State private var confirmArchive = false
    private var path: String { selectedPath.isEmpty ? item.path : selectedPath }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.displayName).dboardFont(size: 17, weight: .semibold).textSelection(.enabled)
                    Text(item.identityLabel + " · " + item.category)
                        .dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
                    if item.name != item.dir && !item.name.isEmpty {
                        Text(item.dir).dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
                    }
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark").frame(width: 32, height: 32).contentShape(Rectangle()) }
                    .buttonStyle(DBoardPlainButtonStyle()).accessibilityLabel("收起技能详情")
            }.padding(18)
HStack(spacing: 8) {
                        Button { vm.copyInvocation(item, path: path) } label: {
                            Label("复制调用", systemImage: "doc.on.doc").dboardFont(size: 12)
                                .frame(maxWidth: .infinity).frame(height: 36)
                        }.buttonStyle(.borderedProminent)
                        Button { vm.toggleFavorite(item) } label: {
                            Image(systemName: vm.favorites.contains(item.id) ? "star.fill" : "star")
                                .frame(width: 34, height: 34)
                        }.buttonStyle(.bordered).accessibilityLabel("切换常用")
                    }
                    .padding(.horizontal, 18).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        caption("用途")
                        Text(item.desc.isEmpty ? "SKILL.md 暂无用途说明" : item.desc)
                            .dboardFont(size: 12).lineSpacing(4).textSelection(.enabled)
                            .lineLimit(showFullDescription ? nil : 6)
                        if item.desc.count > 200 {
                            Button(showFullDescription ? "收起" : "完整用途") { withAnimation { showFullDescription.toggle() } }
                                .buttonStyle(DBoardPlainButtonStyle()).dboardFont(size: 11).foregroundStyle(theme.current.accentPrimary)
                        }
                    }
                    SkillUsageDetail(item: item)
                    noteSection
                    HStack {
                        caption("分类")
                        Spacer()
                        Menu {
                            ForEach(vm.assignableCategories, id: \.self) { category in
                                Button(category) { vm.assign(item, to: category) }
                            }
                            Divider()
                            Button("恢复默认分类") { vm.resetCategory(item) }
                        } label: { Text(item.category).dboardFont(size: 12) }
                            .menuStyle(.borderlessButton).fixedSize()
                    }
                    if item.codexDisabled {
                        Text("Codex 配置已禁用此技能（其他 Agent 状态需分别核对）")
                            .dboardFont(size: 12).foregroundStyle(theme.current.textSecondary)
                    }
                    if item.divergentDefinitions {
                        Text("同名技能存在不同定义，请核对文件来源后调用。").dboardFont(size: 12).foregroundStyle(.orange)
                    }
                    fileSection
                    if !item.problems.isEmpty {
                        Text(item.problems.joined(separator: "\n")).dboardFont(size: 12).foregroundStyle(.orange)
                    }
                    if !documentError.isEmpty {
                        Text(documentError).dboardFont(size: 12).foregroundStyle(.red).textSelection(.enabled)
                    }
                    DisclosureGroup(isExpanded: $showDocument) {
                        if reading { ProgressView().padding(12) }
                        else {
                            SkillDocumentText(text: document)
                                .padding(.top, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } label: {
                        Text("SKILL.md 正文").dboardFont(size: 12, weight: .medium)
                    }
                    if !item.readOnly && item.enabled {
                        Button("归档此技能", role: .destructive) { confirmArchive = true }
                            .buttonStyle(.bordered)
                    } else if !item.readOnly && item.origin == "已归档" {
                        Button("恢复到公共库") { vm.enable(item) }
                            .buttonStyle(.bordered)
                    }
                }.padding(.horizontal, 18).padding(.bottom, 22)
            }
        }
        .foregroundStyle(theme.current.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.current.cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(theme.current.separator.opacity(0.6), lineWidth: 1) }
        .padding(.trailing, 14).padding(.top, 10).padding(.bottom, 14)
        .task(id: path) {
            reading = true; document = ""; documentError = ""
            let location = path + "/SKILL.md"
            let machine = item.remoteMachine
            let cachedDocument = item.remoteDocument
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                if let cachedDocument { return .success(cachedDocument) }
                if let machine {
                    return SkillRemoteDocument.read(location: location, machine: machine)
                }
                return Result { try String(contentsOfFile: location, encoding: .utf8) }
            }.value
            guard !Task.isCancelled else { return }
            switch result {
            case .success(let text): document = text
            case .failure(let error): documentError = "无法读取 SKILL.md：\(error.localizedDescription)"
            }
            reading = false
        }
        .confirmationDialog("归档 \(item.displayName)？", isPresented: $confirmArchive) {
            Button("归档", role: .destructive) { vm.disable(item) }
            Button("取消", role: .cancel) {}
        } message: {
            Text(item.riskyToDisable ? "此技能被其他流程引用，归档可能影响调用。文件会移至本地归档目录。" : "文件会移至本地归档目录。")
        }
    }

    private func caption(_ title: String) -> some View {
        Text(title).dboardFont(size: 11, weight: .medium).foregroundStyle(theme.current.textSecondary)
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                caption("我的用途备注")
                Spacer()
                if !editingNote {
                    Button(vm.note(for: item).isEmpty ? "添加" : "编辑") {
                        noteDraft = vm.note(for: item)
                        withAnimation(.easeInOut(duration: 0.18)) { editingNote = true }
                    }.buttonStyle(DBoardPlainButtonStyle()).dboardFont(size: 11).foregroundStyle(theme.current.accentPrimary)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                }
            }
            if editingNote {
                TextField("用自己的话写一句用途", text: $noteDraft, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...5).dboardFont(size: 12)
                HStack {
                    Button("取消") { withAnimation { editingNote = false } }.buttonStyle(.bordered)
                    Spacer()
                    Button("保存") { vm.setNote(noteDraft, for: item); withAnimation { editingNote = false } }
                        .buttonStyle(.borderedProminent)
                }.controlSize(.small)
            } else if !vm.note(for: item).isEmpty {
                Text(vm.note(for: item)).dboardFont(size: 12).lineSpacing(3).textSelection(.enabled)
            }
        }
    }

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            caption(item.remoteMachine == nil ? "文件位置" : "云端文件位置")
            if item.availableInstallations.count > 1 {
                Picker("查看来源", selection: Binding(get: { path }, set: { selectedPath = $0 })) {
                    ForEach(item.availableInstallations) { installation in
                        Text(installation.source + " · " + installation.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .tag(installation.path)
                    }
                }.labelsHidden().dboardFont(size: 11)
            }
            Text((path == "<built-in>" ? "OpenCode 内置技能" : (path + "/SKILL.md")).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                .dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if item.remoteMachine == nil {
                    Button("打开文件") { NSWorkspace.shared.open(URL(fileURLWithPath: path + "/SKILL.md")) }
                        .buttonStyle(.bordered)
                    Button("Finder") { NSWorkspace.shared.selectFile(path + "/SKILL.md", inFileViewerRootedAtPath: path) }
                        .buttonStyle(.bordered)
                }
                if path != "<built-in>" {
                    Button("复制路径") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(path + "/SKILL.md", forType: .string)
                        vm.actionMsg = "已复制文件路径"
                    }.buttonStyle(.bordered)
                }
            }.dboardFont(size: 11).controlSize(.small)
        }
    }
}

private struct SkillDocumentText: View {
    let text: String
    @EnvironmentObject private var theme: ThemeManager
    var body: some View {
        Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
            .dboardFont(size: 12).lineSpacing(5).textSelection(.enabled)
            .foregroundStyle(theme.current.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
