import SwiftUI
import AppKit

struct DemandBranchRow: Identifiable, Equatable {
    let id: String
    let project: String
    let development: String?
    let environment: String?
    let environmentRole: String?
    var localOnly = false

    var environmentLabel: String {
        environmentRole == "release" ? "发布分支" : "合并分支"
    }
}

enum DemandBranchTableData {
    static func rows(for item: DItem) -> [DemandBranchRow] {
        var rows: [DemandBranchRow] = []
        var positions: [String: Int] = [:]
        let hasManualBranches = !(item.branch ?? "").trimmed.isEmpty && (item.branch ?? "").trimmed != "待定"

        func append(project: String, development: String? = nil,
                    environment: String? = nil, role: String? = nil, localOnly: Bool = false) {
            let project = project.trimmed
            let development = development?.trimmed
            let environment = environment?.trimmed
            guard !project.isEmpty || development?.isEmpty == false || environment?.isEmpty == false else { return }
            let name = project.isEmpty ? "未关联工程" : project
            let key = name.lowercased()
            let position: Int
            if let existing = positions[key] {
                position = existing
            } else {
                position = rows.count
                positions[key] = position
                rows.append(DemandBranchRow(id: key, project: name, development: nil,
                                            environment: nil, environmentRole: nil))
            }
            if let development, !development.isEmpty, development != "待定" {
                rows[position] = DemandBranchRow(id: key, project: name, development: development,
                                                 environment: rows[position].environment,
                                                 environmentRole: rows[position].environmentRole)
            }
            if let environment, !environment.isEmpty {
                rows[position] = DemandBranchRow(id: key, project: name, development: rows[position].development,
                                                 environment: environment, environmentRole: role, localOnly: localOnly)
            }
        }

        let declared = DemandRepositoryEntries.parse(item.project)
        let text = (item.branch ?? "").trimmed
        let entries = text.components(separatedBy: CharacterSet(charactersIn: "；;\n\r"))
            .map(\.trimmed).filter { !$0.isEmpty }
        let declarations = entries.map { entry -> (project: String, branch: String)? in
            guard let separator = entry.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }
            let project = String(entry[..<separator]).trimmed
            let branch = String(entry[entry.index(after: separator)...]).trimmed
            guard !project.isEmpty, !branch.isEmpty else { return nil }
            return (DemandDeliveryProject.name(project), branch)
        }
        if declarations.allSatisfy({ $0 != nil }) && declarations.count == entries.count && !entries.isEmpty {
            for entry in declarations.compactMap({ $0 }) {
                append(project: entry.project, development: entry.branch)
            }
            for project in declared { append(project: DemandDeliveryProject.name(project)) }
        } else if !text.isEmpty {
            for entry in entries {
                let entry = entry.trimmed
                guard !entry.isEmpty else { continue }
                if declared.count == 1, !text.contains(":"), !text.contains("：") {
                    append(project: DemandDeliveryProject.name(declared[0]), development: text)
                } else {
                    append(project: entry)
                }
            }
        }
        if !hasManualBranches {
            for repository in item.executionRepositories {
                let name = DemandDeliveryProject.repositoryName(repository)
                append(project: name, development: repository.branch)
            }
            for project in declared {
                let name = DemandDeliveryProject.name(project)
                append(project: name)
            }
        }
        for repository in item.environmentRepositories {
            let name = DemandDeliveryProject.repositoryName(repository)
            let project = name == DemandDeliveryProject.name(repository.path) && declared.count == 1
                ? DemandDeliveryProject.name(declared[0]) : name
            let target = repository.targetBranch?.trimmed ?? ""
            append(project: project, environment: target.isEmpty ? repository.branch : target,
                   role: repository.role, localOnly: target.isEmpty)
        }
        return rows
    }
}

struct DemandBranchTable: View {
    let rows: [DemandBranchRow]
    var caption = "分支"
    var pasteboard: NSPasteboard = .general
    var feedback: ((String, Bool) -> Void)? = nil
    @EnvironmentObject private var theme: ThemeManager
    @EnvironmentObject private var vm: DBoardViewModel

    private var hasEnvironment: Bool { rows.contains { $0.environment != nil } }
    private var environmentTitle: String {
        rows.contains { $0.environmentRole == "release" } ? "合并／发布分支" : "合并分支"
    }

    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label(caption, systemImage: "arrow.triangle.branch")
                        .dboardFont(size: 12, weight: .medium).foregroundStyle(theme.current.textSecondary)
                    Text("\(rows.count) 个工程").dboardFont(size: 11).foregroundStyle(theme.current.textMuted)
                    Spacer(minLength: 8)
                    Text("双击分支名复制").dboardFont(size: 10).foregroundStyle(theme.current.textMuted)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                    GridRow {
                        header("工程")
                        header("开发分支")
                        if hasEnvironment { header(environmentTitle) }
                    }
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(Color.primary.opacity(0.035))
                    Divider().gridCellColumns(hasEnvironment ? 3 : 2)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        GridRow {
                            Text(row.project).dboardFont(size: 11, weight: .medium)
                                .foregroundStyle(theme.current.textSecondary)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                .gridColumnAlignment(.leading)
                            branch(row.development, id: row.id, kind: "development", label: "开发分支")
                                .gridCellColumns(hasEnvironment ? 1 : 2)
                            if hasEnvironment {
                                if row.localOnly {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("仅记录本地分支").dboardFont(size: 10).foregroundStyle(.secondary)
                                        branch(row.environment, id: row.id, kind: "environment", label: "本地工作树分支")
                                    }
                                } else {
                                    branch(row.environment, id: row.id, kind: "environment", label: row.environmentLabel)
                                }
                            }
                        }
                        .padding(.horizontal, 9).padding(.vertical, 8)
                        .background(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.018))
                        if index < rows.count - 1 {
                            Divider().gridCellColumns(hasEnvironment ? 3 : 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.018), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("demand-branch-table")
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).dboardFont(size: 10, weight: .medium).foregroundStyle(theme.current.textMuted)
    }

    private func branch(_ value: String?, id: String, kind: String, label: String) -> some View {
        let identifier = "demand-branch-" + kind + "-" + id
        return Group {
            if let value, !value.isEmpty {
                Text(value).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.current.accentPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .overlay { DemandBranchCopyArea(identifier: identifier) { copy(value, label: label) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .help("双击复制\(label)：\(value)")
                    .accessibilityLabel(label + " " + value)
                    .accessibilityHint("双击复制完整分支名")
                    .accessibilityAction(named: "复制分支名") { copy(value, label: label) }
            } else {
                Text("未记录").dboardFont(size: 11).foregroundStyle(theme.current.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label + "未记录")
            }
        }
        .accessibilityIdentifier(identifier)
        .accessibilityValue(value ?? "未记录")
    }

    private func copy(_ value: String, label: String) {
        pasteboard.clearContents()
        let copied = pasteboard.setString(value, forType: .string)
        let message = copied ? "已复制\(label)：\(value)" : "复制分支名失败，请重试"
        if let feedback { feedback(message, !copied) }
        else { vm.showFeedback(message, failed: !copied) }
    }
}

private struct DemandBranchCopyArea: NSViewRepresentable {
    let identifier: String
    let copy: () -> Void

    func makeNSView(context: Context) -> DemandBranchCopyView {
        let view = DemandBranchCopyView()
        view.branchIdentifier = identifier
        view.copy = copy
        return view
    }

    func updateNSView(_ view: DemandBranchCopyView, context: Context) { view.copy = copy }
}

final class DemandBranchCopyView: NSView {
    var branchIdentifier = ""
    var copy: () -> Void = {}
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { copy() }
    }
}
