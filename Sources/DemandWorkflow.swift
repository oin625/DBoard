import Foundation
import SwiftUI

struct DemandWorkflow: Codable, Equatable {
    enum Phase: String, Codable {
        case developing = "开发中"
        case developmentComplete = "开发完成"
        case testing = "调试测试中"
        case integrating = "联调中"
        case waitingAcceptance = "待验收"
        case changeReview = "变更待核验"

        var displayName: String {
            switch self {
            case .testing: return "AI 自测中"
            case .integrating: return "人工联调中"
            default: return rawValue
            }
        }
    }

    struct Issue: Codable, Equatable, Identifiable {
        let id: UUID
        let reproduction: String
        let expected: String
        let actual: String
        let evidence: String
        var resolved = false

        var isValid: Bool { [reproduction, expected, actual, evidence].contains { !$0.trimmed.isEmpty } }

        static func note(_ text: String) -> Self {
            Self(id: UUID(), reproduction: "", expected: "", actual: "", evidence: text.trimmed)
        }
    }

    var scopeHash: String
    var humanPhase: Phase?
    var manualIntegrationScope: String? = nil
    var manualAcceptanceCode: String? = nil
    var returnToIntegration = false
    var issues: [Issue] = []

    private static let prefix = "<!-- dboard-workflow:v1:"
    private static let suffix = " -->"

    static func read(_ block: [String]) throws -> Self? {
        let records = block.filter { $0.hasPrefix(prefix) }
        guard !records.isEmpty else { return nil }
        let record = records[0]
        guard records.count == 1, record.hasSuffix(suffix),
              let bytes = Data(base64Encoded: String(record.dropFirst(prefix.count).dropLast(suffix.count))),
              let value = try? JSONDecoder().decode(Self.self, from: bytes),
              value.scopeHash.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil,
              value.humanPhase == nil || value.humanPhase == .integrating || value.humanPhase == .waitingAcceptance,
              [value.manualIntegrationScope, value.manualAcceptanceCode].compactMap({ $0 }).allSatisfy({
                  $0.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
              }),
              value.issues.allSatisfy(\.isValid), Set(value.issues.map(\.id)).count == value.issues.count
        else { throw DemandExecution.ReadError.invalid }
        return value
    }

    func store(in block: inout [String]) throws {
        let encoded = try JSONEncoder().encode(self).base64EncodedString()
        block.removeAll { $0.hasPrefix(Self.prefix) }
        block.insert(Self.prefix + encoded + Self.suffix, at: 1)
    }
}

extension DItem {
    var changeReviewPending: Bool {
        executionScopeNeedsReview || (workflow != nil && workflow?.scopeHash != executionScope)
    }

    var hasManualIntegration: Bool { workflow?.manualIntegrationScope == executionScope }

    var demandPhase: DemandWorkflow.Phase? {
        guard !isIncident, status == .inProgress || status == .suspended,
              workflowReadError == nil, executionReadError == nil, debugPageReadError == nil else { return nil }
        if hasManualIntegration {
            if let code = workflow?.manualAcceptanceCode, executionCodeReview?.codeRevision == code,
               workflow?.humanPhase == .waitingAcceptance { return .waitingAcceptance }
            return .integrating
        }
        if changeReviewPending { return .changeReview }
        guard let execution, execution.stage != .developing else { return .developing }
        if executionNeedsReview { return .developing }
        switch execution.stage {
        case .developing: return .developing
        case .developmentComplete: return .developmentComplete
        case .debugTesting, .debugPageReady: return .testing
        case .testingPassed:
            return workflow?.humanPhase ?? .integrating
        case .checksComplete:
            return debugPageNotNeeded ? workflow?.humanPhase ?? .integrating : .testing
        }
    }

    var demandStatusLabel: String {
        demandPhase.map { "\(status.label) · \($0.displayName)" } ?? status.label
    }

    var canConfirmManualIntegration: Bool {
        guard !isIncident, status == .inProgress, let phase = demandPhase else { return false }
        return [.developing, .developmentComplete, .testing, .changeReview].contains(phase)
    }

    var canConfirmCompletion: Bool {
        status == .inProgress && workflowReadError == nil && executionReadError == nil &&
            debugPageReadError == nil && changeReadError == nil
    }

    var canAcceptDemand: Bool { isIncident || (status == .inProgress && demandPhase == .waitingAcceptance) }
}

extension DItemStore {
    enum IntegrationAction {
        case confirmStarted, pass, record(DemandWorkflow.Issue), resolve(UUID)
    }

    static func updateIntegration(id: String, action: IntegrationAction, at url: URL? = nil) -> Bool {
        guard let original = blockText(id: id, at: url),
              let parsed = CacheParser.parse(content: ItemPriority.p0.sectionPrefix + "\n" + original.joined(separator: "\n")).items.first,
              parsed.id == id, parsed.status == .inProgress else { return false }
        let item = DemandCodeReviews.checked(parsed)
        guard let phase = item.demandPhase else { return false }
        var workflow = item.workflow ?? DemandWorkflow(scopeHash: item.execution?.scopeHash ?? item.executionScope)
        switch action {
        case .confirmStarted:
            guard item.canConfirmManualIntegration else { return false }
            workflow.humanPhase = .integrating
            workflow.manualIntegrationScope = item.executionScope
            workflow.manualAcceptanceCode = nil
            workflow.returnToIntegration = false
        case .pass:
            guard phase == .integrating else { return false }
            if item.hasManualIntegration {
                guard let code = item.executionCodeReview?.codeRevision else { return false }
                workflow.manualAcceptanceCode = code
            }
            for index in workflow.issues.indices { workflow.issues[index].resolved = true }
            workflow.humanPhase = .waitingAcceptance
        case .record(let issue):
            guard phase == .integrating || (phase == .developing && workflow.humanPhase == .integrating),
                  issue.isValid, !workflow.issues.contains(where: { $0.id == issue.id }) else { return false }
            if phase == .integrating { workflow.humanPhase = .integrating }
            workflow.issues.append(issue)
        case .resolve(let id):
            guard phase == .integrating, let index = workflow.issues.firstIndex(where: { $0.id == id && !$0.resolved }) else { return false }
            workflow.issues[index].resolved = true
        }
        return mutate(at: url) { lines in
            guard let range = blockRange(lines, id: id), Array(lines[range]) == original else { return false }
            var block = original
            do { try workflow.store(in: &block) } catch { return false }
            lines.replaceSubrange(range, with: block)
            return true
        }
    }
}

struct DemandIntegrationControls: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let item: DItem
    var workspaceKeyboard = false
    @State private var recording = false
    @State private var saving = false

    var body: some View {
        let canRecord = item.demandPhase == .integrating ||
            (item.demandPhase == .developing && item.workflow?.humanPhase == .integrating)
        VStack(alignment: .leading, spacing: 6) {
            if item.workflowReadError != nil {
                Label("联调记录无法读取", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            }
            if item.canConfirmManualIntegration {
                let entry: (hint: String, title: String) = switch item.demandPhase {
                case .changeReview:
                    ("追加变更使旧核验结论需要复查。若当前范围已开始联调，可在这里确认。", "同步为人工联调中")
                case .testing:
                    ("AI 自测通过后会自动进入人工联调，也可以提前进入。", "提前进入人工联调")
                default:
                    ("进入人工联调后，可以记录问题或确认联调通过。", "开始人工联调")
                }
                Text(entry.hint).foregroundStyle(.secondary)
                if item.demandPhase == .changeReview, !item.changes.isEmpty {
                    DisclosureGroup("待核对的追加变更 · \(item.changes.count) 条") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(item.changes.reversed()) { change in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(change.id).font(.system(size: 12, weight: .medium, design: .monospaced))
                                        Text(change.createdAt, format: .dateTime.month().day().hour().minute())
                                            .foregroundStyle(.secondary)
                                    }
                                    DemandSpellContentView(text: change.intent, fontSize: 12)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }.padding(.top, 6)
                    }
                    .disclosureGroupStyle(DemandKeyboardDisclosureStyle())
                }
                Button(entry.title) { update(.confirmStarted) }
                    .demandButtonStyle(DefaultButtonStyle())
                    .workspaceKeyboardControl("integration-confirm-started-" + item.id, enabled: workspaceKeyboard)
            }
            if item.status == .inProgress, item.hasManualIntegration,
               item.workflow?.manualAcceptanceCode != nil, item.demandPhase == .integrating {
                Text("当前代码待核对。若代码已变化，请复测后再次确认联调通过。")
                    .foregroundStyle(.secondary)
            }
            if item.status == .inProgress, canRecord {
                HStack {
                    if item.demandPhase == .integrating {
                        Button("联调通过") { update(.pass) }
                            .demandButtonStyle(DefaultButtonStyle())
                            .workspaceKeyboardControl("integration-pass-" + item.id, enabled: workspaceKeyboard)
                    }
                    Button("记录联调问题") { recording = true }
                        .demandButtonStyle(DefaultButtonStyle())
                        .workspaceKeyboardControl("integration-record-" + item.id, enabled: workspaceKeyboard)
                }
            }
            if let issues = item.workflow?.issues, !issues.isEmpty {
                DisclosureGroup("联调问题 · \(issues.filter { !$0.resolved }.count) 项待复测") {
                    ForEach(issues) { issue in
                        DisclosureGroup(issue.resolved ? "已复测 · \(summary(issue))" : summary(issue)) {
                            if !issue.reproduction.isEmpty { Text("复现方式：\(issue.reproduction)").textSelection(.enabled) }
                            if !issue.expected.isEmpty { Text("预期结果：\(issue.expected)").textSelection(.enabled) }
                            if !issue.actual.isEmpty { Text("实际结果：\(issue.actual)").textSelection(.enabled) }
                            if !issue.evidence.isEmpty {
                                DemandSpellContentView(text: issue.evidence, fontSize: 12)
                            }
                            if item.status == .inProgress, item.demandPhase == .integrating, !issue.resolved {
                                Button("确认复测通过") { update(.resolve(issue.id)) }
                            }
                        }
                        .disclosureGroupStyle(DemandKeyboardDisclosureStyle())
                    }
                }
                .disclosureGroupStyle(DemandKeyboardDisclosureStyle())
            }
        }
        .dboardFont(size: 12)
        .disabled(saving)
        .sheet(isPresented: $recording) {
            DemandIntegrationIssueEditor { issue, finished in
                update(.record(issue), finished: finished)
            }
        }
    }

    private func summary(_ issue: DemandWorkflow.Issue) -> String {
        var text = issue.actual.isEmpty ? issue.evidence : issue.actual
        for image in DemandImageMarkdown.references(in: text).reversed() {
            text = (text as NSString).replacingCharacters(in: image.range, with: "[截图]")
        }
        return String(DemandReminder.singleLine(text).prefix(80))
    }

    private func update(_ action: DItemStore.IntegrationAction, finished: ((Bool) -> Void)? = nil) {
        saving = true
        let id = item.id
        vm.markSelfWrite()
        DispatchQueue.global(qos: .userInitiated).async {
            let saved = DItemStore.updateIntegration(id: id, action: action)
            DispatchQueue.main.async {
                saving = false
                vm.afterWrite(saved, fail: "联调状态或代码版本已变化，请核对后重试", success: "联调记录已更新")
                finished?(saved)
            }
        }
    }
}

private struct DemandIntegrationIssueEditor: View {
    @Environment(\.dismiss) private var dismiss
    let save: (DemandWorkflow.Issue, @escaping (Bool) -> Void) -> Void
    @State private var note = ""
    @State private var saving = false
    @State private var failed = false

    var body: some View {
        let issue = DemandWorkflow.Issue.note(note)
        VStack(alignment: .leading, spacing: 12) {
            Text("记录联调问题").dboardFont(size: 16, weight: .semibold)
            DemandSpellField(text: $note, title: "联调问题", placeholder: "描述问题，或直接粘贴截图、traceId、日志等",
                             autofocus: true, height: 180)
            if failed { Text("保存失败，请核对需求当前阶段后重试").foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存问题") {
                    saving = true
                    save(issue) { saved in
                        saving = false
                        failed = !saved
                        if saved { dismiss() }
                    }
                }.keyboardShortcut(.defaultAction).disabled(!issue.isValid)
            }
        }
        .padding(20).frame(width: 500).disabled(saving)
    }
}
