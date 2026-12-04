import SwiftUI

/// A navigable directory map. Connections describe library organization, not runtime activation.
struct SkillRelationshipMap: View {
    @EnvironmentObject private var vm: SkillsViewModel
    @EnvironmentObject private var theme: ThemeManager
    @FocusState private var focusedSkill: String?

    private let agents = ["Qwen", "Pi", "CloudCLI", "OpenCodeCLI", "Qoder CN"]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                node("公共库", icon: "square.stack.3d.up", count: vm.publicItems.count,
                     subtitle: "统一维护 · Qwen 共享目录 / CloudCLI 启动索引")
                    .frame(maxWidth: vm.mapExpandedScopes.contains("公共库") ? 700 : 460)
                    .anchorPreference(key: SkillGraphBounds.self, value: .bounds) { ["公共库": $0] }
                Color.clear.frame(height: 64)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(agents, id: \.self) { agent in
                            agentNode(agent).frame(minWidth: 180)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 18, alignment: .top),
                                        GridItem(.flexible(), spacing: 18, alignment: .top)],
                              alignment: .center, spacing: 32) {
                        ForEach(agents, id: \.self) { agent in agentNode(agent) }
                    }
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
            }.padding(28).frame(maxWidth: .infinity)
                .backgroundPreferenceValue(SkillGraphBounds.self) { anchors in
                    GeometryReader { geometry in
                        SkillGraphConnections(bounds: anchors.mapValues { geometry[$0] })
                            .foregroundStyle(theme.current.accentPrimary.opacity(0.65))
                    }.allowsHitTesting(false).accessibilityHidden(true)
                }
        }.foregroundStyle(theme.current.textPrimary)
    }

    private func agentNode(_ agent: String) -> some View {
        node(agent, icon: agent == "CloudCLI" ? "cloud" : "terminal",
             count: vm.libraryItems(for: agent).count,
             subtitle: agent == "Pi" ? "公共 \(vm.publicItems.count) · 独立 \(vm.independentItems(for: agent).count)" :
                (agent == "CloudCLI" ? "公共索引 \(vm.publicItems.count) · 独立 \(vm.independentItems(for: agent).count)" :
                    (agent == "OpenCodeCLI" ? "云端独立技能" : "独立技能")))
            .anchorPreference(key: SkillGraphBounds.self, value: .bounds) { [agent: $0] }
    }

    private func node(_ scope: String, icon: String, count: Int, subtitle: String) -> some View {
        let open = vm.mapExpandedScopes.contains(scope)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if open { vm.mapExpandedScopes.remove(scope) } else { vm.mapExpandedScopes.insert(scope) }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: icon).dboardFont(size: 20)
                        .foregroundStyle(theme.current.accentPrimary)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text(scope).dboardFont(size: 15, weight: .semibold).lineLimit(1).minimumScaleFactor(0.85)
                            Text("\(count)").dboardFont(size: 12).monospacedDigit()
                                .foregroundStyle(theme.current.textSecondary)
                        }
                        Text(subtitle).dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .dboardFont(size: 11).foregroundStyle(theme.current.textSecondary)
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(scope + (open ? "，收起节点" : "，展开节点"))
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
            if selected {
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
    let bounds: [String: CGRect]
    var body: some View {
        if let root = bounds["公共库"] {
            let leaves = bounds.filter { $0.key != "公共库" }.map(\.value)
            let firstRowY = leaves.map(\.minY).min() ?? root.maxY
            let branchY = root.maxY + 28
            let origin = CGPoint(x: root.midX, y: root.maxY)
            ZStack(alignment: .topLeading) {
                Path { path in
                    for leaf in leaves {
                        path.move(to: origin)
                        path.addLine(to: CGPoint(x: root.midX, y: branchY))
                        if leaf.minY > firstRowY + 10 {
                            let outerX = leaf.midX < root.midX ? leaf.minX - 14 : leaf.maxX + 14
                            path.addLine(to: CGPoint(x: outerX, y: branchY))
                            path.addLine(to: CGPoint(x: outerX, y: leaf.minY - 16))
                            path.addLine(to: CGPoint(x: leaf.midX, y: leaf.minY - 16))
                        } else {
                            path.addLine(to: CGPoint(x: leaf.midX, y: branchY))
                        }
                        path.addLine(to: CGPoint(x: leaf.midX, y: leaf.minY))
                    }
                }.stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                Circle().frame(width: 7, height: 7).position(origin)
                ForEach(Array(leaves.enumerated()), id: \.offset) { _, leaf in
                    Circle().frame(width: 7, height: 7).position(x: leaf.midX, y: leaf.minY)
                }
            }
        }
    }
}
