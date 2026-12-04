import SwiftUI

/// A navigable directory map. Connections describe library organization, not runtime activation.
struct SkillRelationshipMap: View {
    @EnvironmentObject private var vm: SkillsViewModel
    @EnvironmentObject private var theme: ThemeManager
    @FocusState private var focusedSkill: String?

    private let agents = ["Qwen", "CloudCLI", "Codex", "Qoder CN", "QoderWork", "Claude"]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("技能关系").dboardFont(size: 18, weight: .semibold).padding(.bottom, 24)
                node("公共库", icon: "square.stack.3d.up", count: vm.publicItems.count,
                     subtitle: "统一维护 · Qwen 共享目录 / CloudCLI 启动索引")
                    .frame(maxWidth: 700)
                VStack(spacing: 0) {
                    Rectangle().fill(theme.current.separator).frame(width: 1, height: 22)
                    Text("公共库与各 Agent 来源").dboardFont(size: 10)
                        .foregroundStyle(theme.current.textSecondary).padding(.horizontal, 12)
                    GeometryReader { geometry in
                        RelationshipBranches(branches: max(1, Int((geometry.size.width + 18) / 263)))
                            .stroke(theme.current.separator, lineWidth: 1)
                    }.frame(height: 24)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 245), spacing: 18, alignment: .top)], alignment: .center, spacing: 18) {
                    ForEach(agents, id: \.self) { agent in
                        node(agent, icon: agent == "CloudCLI" ? "cloud" : "terminal",
                             count: agent == "CloudCLI" ? vm.publicItems.count : vm.independentItems(for: agent).count,
                             subtitle: agent == "CloudCLI" ? "公共索引接入 · 本地正文" : "独立技能 · 不重复计入公共库")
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
        }.foregroundStyle(theme.current.textPrimary)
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
                            Text(scope).dboardFont(size: 15, weight: .semibold)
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
                        Text("没有独立技能，旧入口可在留存中查看")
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

private struct RelationshipBranches: Shape {
    let branches: Int
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: 0))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.midY))
        path.move(to: CGPoint(x: rect.width / CGFloat(branches * 2), y: rect.midY))
        path.addLine(to: CGPoint(x: rect.width * (1 - 1 / CGFloat(branches * 2)), y: rect.midY))
        for index in 0..<branches {
            let x = rect.width * (CGFloat(index) + 0.5) / CGFloat(branches)
            path.move(to: CGPoint(x: x, y: rect.midY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        return path
    }
}
