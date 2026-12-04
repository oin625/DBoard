import SwiftUI

/// A navigable directory map. Connections describe library organization, not runtime activation.
struct SkillRelationshipMap: View {
    @EnvironmentObject private var vm: SkillsViewModel
    @EnvironmentObject private var theme: ThemeManager
    let browse: (String, String) -> Void

    private let agents = ["Qwen", "CloudCLI", "Codex", "Qoder CN", "QoderWork", "Claude"]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 7) {
                    Text("技能关系").dboardFont(size: 18, weight: .semibold)
                    Text("先看公共库，再看各 Agent 的独立技能。展开节点查看分类。")
                        .dboardFont(size: 12).foregroundStyle(theme.current.textSecondary)
                }.padding(.bottom, 24)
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
                Button { browse("留存与兼容", "全部") } label: {
                    Label("留存与兼容 · \(vm.assetItems.count)", systemImage: "archivebox")
                        .dboardFont(size: 12)
                }.buttonStyle(.borderless).padding(.top, 24)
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
                        Button("查看全部") { browse(scope == "CloudCLI" ? "公共库" : scope, "全部") }
                            .buttonStyle(.borderless).dboardFont(size: 11).padding(8)
                        ForEach(vm.categoryCounts(for: scope), id: \.0) { category in
                            Button {
                                browse(scope == "CloudCLI" ? "公共库" : scope, category.0)
                            } label: {
                                HStack {
                                    Text(category.0).dboardFont(size: 12)
                                    Spacer(minLength: 8)
                                    Text("\(category.1)").dboardFont(size: 11).monospacedDigit()
                                        .foregroundStyle(theme.current.textSecondary)
                                    Image(systemName: "chevron.right").dboardFont(size: 9)
                                        .foregroundStyle(theme.current.textSecondary)
                                }.padding(.horizontal, 8).padding(.vertical, 7).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding(8)
            }
        }
        .background(theme.current.cardFill.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.current.separator.opacity(0.6), lineWidth: 1) }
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
