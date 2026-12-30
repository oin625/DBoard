import SwiftUI

/// A navigable directory map. Connections describe library organization, not runtime activation.
struct SkillRelationshipMap: View {
    @EnvironmentObject private var vm: SkillsViewModel
    @EnvironmentObject private var theme: ThemeManager
    @FocusState private var focusedSkill: String?
    @StateObject private var rules = GlobalRulesLibraryModel()
    @State private var openRule: String?
    var isActive = true

    private let agents = SkillsViewModel.agentOrder

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                tree(rootID: "公共库") {
                    node("公共库", icon: "square.stack.3d.up", count: vm.publicItems.count, subtitle: "")
                        .frame(maxWidth: vm.mapExpandedScopes.contains("公共库") ? 700 : 320)
                } leaves: { vertical in
                    ForEach(agents, id: \.self) { agent in
                        compactAgent(agent, vertical: vertical).frame(width: vertical ? 160 : 300)
                    }
                }
                ForEach(agents.filter { vm.mapExpandedScopes.contains($0) }, id: \.self) { agent in
                    expandedAgent(agent).frame(maxWidth: 700).padding(.top, 24)
                }
                Group {
                    if vm.mapExpandedScopes.contains("留存与兼容") {
                        node("留存与兼容", icon: "archivebox", count: vm.assetItems.count,
                             subtitle: "旧入口与保留文件").frame(maxWidth: 700)
                    } else {
                        Button { vm.mapExpandedScopes.insert("留存与兼容") } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "archivebox")
                                Text("留存与兼容")
                                Text("\(vm.assetItems.count)").monospacedDigit()
                                Image(systemName: "chevron.right").dboardFont(size: 9)
                            }.dboardFont(size: 11).padding(.horizontal, 10).padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(theme.current.textSecondary)
                            .accessibilityLabel("展开留存与兼容")
                    }
                }.padding(.top, 18)
                Divider().frame(maxWidth: 700).padding(.vertical, 28)
                tree(rootID: GlobalRuleDocument.shared.id) {
                    ruleNode(.shared, vertical: true, root: true).frame(maxWidth: 320)
                } leaves: { vertical in
                    ForEach(GlobalRuleDocument.agents) { document in
                        ruleNode(document, vertical: vertical).frame(width: vertical ? 100 : 300)
                    }
                }
                if openRule != nil && isActive {
                    GlobalRuleEditor(model: rules) { openRule = nil }
                        .frame(maxWidth: 700).frame(height: 420)
                        .padding(.top, 18)
                }
            }.padding(28).frame(maxWidth: .infinity)
        }.foregroundStyle(theme.current.textPrimary)
    }

    private func tree<Root: View, Leaves: View>(rootID: String, @ViewBuilder root: () -> Root,
                                               @ViewBuilder leaves: (Bool) -> Leaves) -> some View {
        VStack(spacing: 0) {
            root().anchorPreference(key: SkillGraphBounds.self, value: .bounds) { [rootID: $0] }
            Color.clear.frame(height: 48)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) { leaves(true) }
                VStack(alignment: .leading, spacing: 12) { leaves(false) }
                    .frame(maxWidth: 460, alignment: .trailing)
            }
        }
        .backgroundPreferenceValue(SkillGraphBounds.self) { anchors in
            GeometryReader { geometry in
                SkillGraphConnections(rootID: rootID, bounds: anchors.mapValues { geometry[$0] })
                    .foregroundStyle(theme.current.accentPrimary.opacity(0.55))
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .transformPreference(SkillGraphBounds.self) { $0 = [:] }
    }

    private func ruleNode(_ document: GlobalRuleDocument, vertical: Bool, root: Bool = false) -> some View {
        let open = openRule == document.id
        let title = root ? "公共规则库" : document.title
        return Button {
            if open { openRule = nil }
            else { rules.select(document); openRule = document.id }
        } label: {
            VStack(alignment: root || !vertical ? .leading : .center, spacing: 6) {
                if root {
                    nodeHeading(title, icon: "square.stack.3d.up", count: 1, subtitle: "", open: open)
                } else {
                    compactHeading(title, icon: "doc.text", count: nil, subtitle: "", open: open, vertical: vertical)
                }
                Label(document.displayPath, systemImage: "doc.text")
                    .dboardFont(size: root ? 11 : 10).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(theme.current.accentPrimary)
                    .padding(.horizontal, root ? 16 : 10).padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, alignment: root || !vertical ? .leading : .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title + (open ? "，收起规则" : "，编辑规则"))
        .accessibilityIdentifier("global-rule-" + document.id)
        .background(root ? theme.current.cardFill.opacity(0.88) : compactFill(open),
                    in: RoundedRectangle(cornerRadius: root ? 12 : 10))
        .overlay {
            RoundedRectangle(cornerRadius: root ? 12 : 10)
                .strokeBorder(root ? theme.current.separator.opacity(0.6) : compactBorder(open), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .anchorPreference(key: SkillGraphBounds.self, value: .bounds) { [document.id: $0] }
    }

    private func agentSubtitle(_ agent: String) -> String {
        if agent == "Pi" { return "公共 \(vm.publicItems.count) · 独立 \(vm.independentItems(for: agent).count)" }
        if agent == "CloudCLI" { return "公共 \(vm.publicItems.count) · 独立 \(vm.independentItems(for: agent).count)" }
        return agent == "OpenCodeCLI" ? "云端技能" : "独立技能"
    }

    private func compactAgent(_ agent: String, vertical: Bool) -> some View {
        let open = vm.mapExpandedScopes.contains(agent)
        return VStack(spacing: 0) {
            Button {
                if open { vm.mapExpandedScopes.remove(agent) } else { vm.mapExpandedScopes.insert(agent) }
            } label: {
                compactAgentLabel(agent, open: open, vertical: vertical)
            }.buttonStyle(.plain)
                .accessibilityLabel(agent + (open ? "，收起技能" : "，展开技能"))
            libraryLocations(agent, compact: true)
                .padding(.horizontal, 10).padding(.bottom, 10)
        }
        .background(compactFill(open), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(compactBorder(open), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .anchorPreference(key: SkillGraphBounds.self, value: .bounds) { [agent: $0] }
    }

    private func compactAgentLabel(_ agent: String, open: Bool, vertical: Bool) -> some View {
        compactHeading(agent, icon: agent == "CloudCLI" ? "cloud" : "terminal",
                       count: vm.libraryItems(for: agent).count, subtitle: agentSubtitle(agent),
                       open: open, vertical: vertical)
    }

    private func compactFill(_ open: Bool) -> Color {
        open ? theme.current.accentPrimary.opacity(0.08) : theme.current.cardFill.opacity(0.25)
    }

    private func compactBorder(_ open: Bool) -> Color {
        open ? theme.current.accentPrimary.opacity(0.5) : theme.current.separator.opacity(0.6)
    }

    private func compactHeading(_ title: String, icon: String, count: Int?, subtitle: String,
                                open: Bool, vertical: Bool) -> some View {
        let name = Text(title).dboardFont(size: 13, weight: .semibold)
            .multilineTextAlignment(.center).lineLimit(count == nil ? 2 : 1).minimumScaleFactor(0.8)
        let indicator = Image(systemName: open ? "chevron.up" : "chevron.down")
            .dboardFont(size: 9).foregroundStyle(theme.current.textSecondary)
        return Group {
            if vertical {
                VStack(spacing: 9) {
                    Image(systemName: icon).dboardFont(size: 22).foregroundStyle(theme.current.accentPrimary)
                    if let count {
                        HStack(spacing: 6) { name; compactCount(count); indicator }
                    } else {
                        name
                    }
                    if !subtitle.isEmpty {
                        Text(subtitle).dboardFont(size: 10).foregroundStyle(theme.current.textSecondary)
                    }
                }.frame(maxWidth: .infinity).frame(height: 84)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: icon).dboardFont(size: 20).foregroundStyle(theme.current.accentPrimary)
                    name
                    Spacer()
                    if let count { compactCount(count) }
                    indicator
                }.padding(.horizontal, 14).frame(height: 54)
            }
        }
        .contentShape(Rectangle())
    }

    private func nodeHeading(_ title: String, icon: String, count: Int, subtitle: String, open: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).dboardFont(size: 20)
                .foregroundStyle(theme.current.accentPrimary).frame(width: 30)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(title).dboardFont(size: 15, weight: .semibold).lineLimit(1).minimumScaleFactor(0.85)
                    Text("\(count)").dboardFont(size: 12).monospacedDigit()
                        .foregroundStyle(theme.current.textSecondary)
                }
                if !subtitle.isEmpty {
                    Text(subtitle).dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: open ? "chevron.up" : "chevron.down")
                .dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }

    private func compactCount(_ count: Int) -> some View {
        Text("\(count)").dboardFont(size: 11).monospacedDigit().foregroundStyle(theme.current.textSecondary)
    }

    private func libraryLocations(_ scope: String, compact: Bool = false) -> some View {
        let local = vm.localLibraryPaths(for: scope)
        let remote = vm.remoteLibraryPaths(for: scope)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(compact ? Array(local.prefix(1)) : local, id: \.self) { path in
                let display = (path as NSString).abbreviatingWithTildeInPath
                Label(display, systemImage: "folder")
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(theme.current.accentPrimary)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { vm.openLibraryFolder(path) }
                    .help("双击在访达打开 \(path)")
                    .accessibilityIdentifier("skill-library-folder-" + scope)
                    .accessibilityAction(named: Text("在访达打开")) { vm.openLibraryFolder(path) }
            }
            if !compact || local.isEmpty {
                ForEach(compact ? Array(remote.prefix(1)) : remote, id: \.self) { path in
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(path, forType: .string)
                        vm.actionMsg = "已复制云端目录路径"
                    } label: {
                        Label(path, systemImage: "cloud")
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .buttonStyle(.link)
                    .help("复制云端目录 \(path)")
                }
            }
        }
        .dboardFont(size: compact ? 10 : 11)
    }

    private func expandedAgent(_ agent: String) -> some View {
        node(agent, icon: agent == "CloudCLI" ? "cloud" : "terminal",
             count: vm.libraryItems(for: agent).count, subtitle: agentSubtitle(agent))
    }

    private func node(_ scope: String, icon: String, count: Int, subtitle: String) -> some View {
        let open = vm.mapExpandedScopes.contains(scope)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if open { vm.mapExpandedScopes.remove(scope) } else { vm.mapExpandedScopes.insert(scope) }
            } label: {
                nodeHeading(scope, icon: icon, count: count, subtitle: subtitle, open: open)
            }.buttonStyle(.plain)
                .accessibilityLabel(scope + (open ? "，收起节点" : "，展开节点"))
            libraryLocations(scope)
                .padding(.horizontal, 16).padding(.bottom, 10)
            if open {
                Divider().padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 3) {
                    if count == 0 {
                        Text(scope == "OpenCodeCLI" ? (vm.usageSnapshot.agent(scope).error ?? "云端目录尚未同步") : "没有独立技能")
                            .dboardFont(size: 11).foregroundStyle(theme.current.textSecondary).padding(8)
                    } else {
                        let categories = vm.categoryCounts(for: scope)
                        let keys = Set(categories.map { scope + "::" + $0.0 })
                        Button(keys.isSubset(of: vm.mapExpandedCategories) ? "收起全部分类" : "展开全部分类") {
                            if keys.isSubset(of: vm.mapExpandedCategories) {
                                vm.mapExpandedCategories.subtract(keys)
                            } else { vm.mapExpandedCategories.formUnion(keys) }
                        }.buttonStyle(.borderless).dboardFont(size: 11).padding(8)
                        ForEach(categories, id: \.0) { category in
                            let key = scope + "::" + category.0
                            let categoryOpen = vm.mapExpandedCategories.contains(key)
                            VStack(alignment: .leading, spacing: 3) {
                                Button {
                                    if categoryOpen { vm.mapExpandedCategories.remove(key) }
                                    else { vm.mapExpandedCategories.insert(key) }
                                } label: {
                                    HStack {
                                        Image(systemName: categoryOpen ? "chevron.down" : "chevron.right")
                                            .dboardFont(size: 9).foregroundStyle(theme.current.textSecondary)
                                        Text(category.0).dboardFont(size: 12, weight: .medium)
                                        Spacer(minLength: 8)
                                        Text("\(category.1)").dboardFont(size: 11).monospacedDigit()
                                            .foregroundStyle(theme.current.textSecondary)
                                    }.padding(.horizontal, 8).padding(.vertical, 7).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                    .accessibilityLabel(category.0 + (categoryOpen ? "，收起分类" : "，展开分类"))
                                if categoryOpen {
                                    ForEach(vm.mapSkills(for: scope, category: category.0)) { item in
                                        skill(item, scope: scope)
                                    }
                                }
                            }
                        }
                    }
                }.padding(8)
            }
        }
        .background(theme.current.cardFill.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.current.separator.opacity(0.6), lineWidth: 1) }
    }
    private func skill(_ item: SkillItem, scope: String) -> some View {
        let selected = vm.selectionID == item.id && vm.mapSelectionScope == scope
        let focusID = scope + "::" + item.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                vm.selectMapSkill(item, scope: scope)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.displayName).dboardFont(size: 12, weight: .semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(item.libraryDescription).dboardFont(size: 11)
                            .foregroundStyle(theme.current.textSecondary).lineLimit(2)
                        SkillUsageBadges(item: item, agent: ["公共库", "留存与兼容"].contains(scope) ? nil : scope)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "doc.text")
                        .dboardFont(size: 11)
                        .foregroundStyle(selected ? theme.current.accentPrimary : theme.current.textSecondary)
                }.padding(9).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).focused($focusedSkill, equals: focusID)
                .background(selected ? theme.current.accentPrimary.opacity(0.08) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
            if selected && isActive {
                SkillLibraryDetail(item: item, close: {
                    vm.selectionID = nil
                    focusedSkill = focusID
                }).id(focusID)
                    .frame(height: 460)
            }
        }.padding(.leading, 12)
    }

}

private struct SkillGraphBounds: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

private struct SkillGraphConnections: View {
    let rootID: String
    let bounds: [String: CGRect]
    var body: some View {
        if let root = bounds[rootID] {
            let leaves = bounds.filter { $0.key != rootID }.map(\.value).sorted { $0.minX < $1.minX }
            let verticalTree = (leaves.map(\.minY).max() ?? 0) - (leaves.map(\.minY).min() ?? 0) > 10
            Path { path in
                let junction = root.maxY + 24
                path.move(to: CGPoint(x: root.midX, y: root.maxY))
                path.addLine(to: CGPoint(x: root.midX, y: junction))
                if verticalTree, let first = leaves.first {
                    let trunk = first.minX - 24
                    path.addQuadCurve(to: CGPoint(x: root.midX - 8, y: junction + 8),
                                      control: CGPoint(x: root.midX, y: junction + 8))
                    path.addLine(to: CGPoint(x: trunk + 8, y: junction + 8))
                    path.addQuadCurve(to: CGPoint(x: trunk, y: junction + 16),
                                      control: CGPoint(x: trunk, y: junction + 8))
                    path.addLine(to: CGPoint(x: trunk, y: leaves.map(\.midY).max() ?? junction))
                    for leaf in leaves {
                        path.move(to: CGPoint(x: trunk, y: leaf.midY))
                        path.addLine(to: CGPoint(x: leaf.minX, y: leaf.midY))
                    }
                } else if let first = leaves.first, let last = leaves.last {
                    path.move(to: CGPoint(x: first.midX, y: junction))
                    path.addLine(to: CGPoint(x: last.midX, y: junction))
                    for leaf in leaves {
                        path.move(to: CGPoint(x: leaf.midX, y: junction))
                        path.addLine(to: CGPoint(x: leaf.midX, y: leaf.minY))
                    }
                }
            }.stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }
}
