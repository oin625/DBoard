import SwiftUI
import AppKit

struct GlobalRuleDocument: Identifiable {
    let title: String
    let relativePath: String
    var id: String { relativePath }
    var displayPath: String { "~/" + relativePath }

    static let shared = Self(title: "公共全局规则", relativePath: ".AGENTS.md")
    static let agents: [Self] = [
        .init(title: "Codex", relativePath: ".codex/AGENTS.md"),
        .init(title: "Claude Code / OpenCode Runner", relativePath: ".claude/CLAUDE.md"),
        .init(title: "Qwen Code", relativePath: ".qwen/QWEN.md"),
        .init(title: "Pi", relativePath: ".pi/agent/AGENTS.md"),
        .init(title: "Qoder CN", relativePath: ".qoder-cn/AGENTS.md"),
        .init(title: "Zed", relativePath: ".config/zed/AGENTS.md")
    ]
}

struct GlobalRuleStore {
    struct Snapshot: Equatable {
        let url: URL
        let data: Data?
        let text: String
    }

    enum RuleError: LocalizedError {
        case invalidText, changedOnDisk

        var errorDescription: String? {
            switch self {
            case .invalidText: return "规则文件不是 UTF-8 文本。"
            case .changedOnDisk: return "文件已在 D 板外修改，草稿未写入。请先复制草稿中的改动，再重新读取。"
            }
        }
    }

    var home = FileManager.default.homeDirectoryForCurrentUser

    func load(_ document: GlobalRuleDocument) throws -> Snapshot {
        let source = home.appendingPathComponent(document.relativePath)
        let url = source.resolvingSymlinksInPath()
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            // A dangling link is not a new document: never replace the link with a file.
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: source.path)) != nil { throw error }
            return Snapshot(url: url, data: nil, text: "")
        }
        guard let text = String(data: data, encoding: .utf8) else { throw RuleError.invalidText }
        return Snapshot(url: url, data: data, text: text)
    }

    func save(_ text: String, for document: GlobalRuleDocument, basedOn original: Snapshot) throws -> Snapshot {
        let current = try load(document)
        guard current == original else { throw RuleError.changedOnDisk }
        let bytes = Data(text.utf8)
        try FileManager.default.createDirectory(at: current.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: current.url, options: .atomic)
        return Snapshot(url: current.url, data: bytes, text: text)
    }
}

final class GlobalRulesLibraryModel: ObservableObject {
    struct Draft {
        let original: GlobalRuleStore.Snapshot
        var text: String
        var isModified: Bool { !text.utf8.elementsEqual(original.text.utf8) }
    }

    @Published private(set) var selection = GlobalRuleDocument.shared
    @Published private(set) var drafts: [String: Draft] = [:]
    @Published private(set) var error: String?
    @Published private(set) var saved = false
    private let store = GlobalRuleStore()

    var draft: Draft? { drafts[selection.id] }
    var text: String {
        get { draft?.text ?? "" }
        set {
            drafts[selection.id]?.text = newValue
            saved = false
        }
    }

    func select(_ document: GlobalRuleDocument) {
        selection = document
        error = nil
        saved = false
        if draft?.isModified != true { reload() }
    }

    func reload() {
        do {
            let original = try store.load(selection)
            drafts[selection.id] = Draft(original: original, text: original.text)
            error = nil
        } catch {
            // Leave any existing draft available for copying when the source cannot be read.
            self.error = error.localizedDescription
        }
        saved = false
    }

    func save() {
        guard let draft, draft.isModified else { return }
        do {
            let snapshot = try store.save(draft.text, for: selection, basedOn: draft.original)
            drafts[selection.id] = Draft(original: snapshot, text: snapshot.text)
            error = nil
            saved = true
        } catch {
            self.error = error.localizedDescription
            saved = false
        }
    }
}

struct GlobalRuleEditor: View {
    @ObservedObject var model: GlobalRulesLibraryModel
    var close: () -> Void
    @EnvironmentObject private var theme: ThemeManager
    @State private var confirmReload = false

    var body: some View {
        editor
            .padding(16)
            .background(theme.current.cardFill.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.current.separator.opacity(0.6)).allowsHitTesting(false) }
            .confirmationDialog("舍弃当前草稿并重新读取？", isPresented: $confirmReload, titleVisibility: .visible) {
                Button("舍弃并重新读取", role: .destructive) { model.reload() }
                Button("取消", role: .cancel) {}
            }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.selection.title).dboardFont(size: 16, weight: .semibold)
                        .foregroundStyle(theme.current.textPrimary)
                    Text(model.selection.displayPath).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.current.textMuted).textSelection(.enabled)
                }
                Spacer(minLength: 6)
                Button("重新读取") {
                    if model.draft?.isModified == true { confirmReload = true }
                    else { model.reload() }
                }
                Button("保存") { model.save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(model.draft?.isModified != true)
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("收起规则编辑器")
            }
            if let error = model.error {
                Label(error, systemImage: "exclamationmark.circle").dboardFont(size: 11)
                    .foregroundStyle(Color.orange)
            }
            if model.draft != nil {
                TextEditor(text: $model.text)
                    .id(model.selection.id)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(theme.current.textPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(theme.current.textPrimary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("全局规则正文")
            } else {
                Spacer()
            }
            Text(status).dboardFont(size: 11).foregroundStyle(theme.current.textMuted)
        }
    }

    private var status: String {
        if model.draft?.isModified == true { return "未保存" }
        if model.saved { return "已保存到原文件 · 新会话读取" }
        if let draft = model.draft, draft.original.data == nil { return "文件尚未创建，保存后写入上方路径。" }
        if model.selection.id == GlobalRuleDocument.shared.id { return "已接入的 Agent 在新会话读取这份公共规则。" }
        return "修改直接保存到上方原文件。"
    }
}
