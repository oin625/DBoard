import SwiftUI
import AppKit

struct DemandTechnicalPlanBody: View {
    let markdown: String
    let root: URL
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(PlanDrawing.parts(markdown).enumerated()), id: \.offset) { _, block in
                let part = block.text
                if let path = block.drawing {
                    PlanDrawingPreview(path: path, root: root).id(path)
                } else if part.hasPrefix("#") && !part.contains("\n") {
                    Text(String(part.drop(while: { $0 == "#" || $0 == " " })))
                        .dboardFont(size: part.hasPrefix("# ") ? 17 : 14, weight: .semibold)
                } else {
                    Text(.init(part)).dboardFont(size: 13).lineSpacing(5).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct PlanDrawingPreview: View {
    let path: String
    let root: URL
    @State private var image: NSImage?
    @State private var failure: String?
    @State private var refresh = 0
    private var file: URL { URL(fileURLWithPath: path) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let image {
                DBoardImagePreviewButton(title: file.deletingPathExtension().lastPathComponent, image: { image }) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity)
                }.help("放大查看")
            } else if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                ProgressView("正在渲染图源…").controlSize(.small)
            }
            HStack {
                Text(file.deletingPathExtension().lastPathComponent).foregroundStyle(.secondary)
                Spacer()
                if image != nil {
                    Button("编辑图源") { ExcalidrawWindowManager.shared.open(file) }
                }
                Button(failure == nil ? "刷新" : "重试") { refresh += 1 }
                    .disabled(image == nil && failure == nil)
            }.controlSize(.small)
        }
        .onReceive(NotificationCenter.default.publisher(for: PlanDrawing.saved)) { event in
            if let url = event.object as? URL, url == file.resolvingSymlinksInPath() { refresh += 1 }
        }
        .task(id: refresh) {
            image = nil
            failure = nil
            do {
                let data = try await Task.detached(priority: .userInitiated) { [path, root] in
                    try PlanDrawing.render(PlanDrawing.source(path, root: root), preview: true)
                }.value
                guard !Task.isCancelled else { return }
                image = NSImage(data: data)
                if image == nil { failure = "无法显示绘图，请检查图源。" }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}

struct DemandTechnicalPlanSection: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let item: DItem
    let cacheURL: URL
    @State private var codeReviewReason: String?
    @State private var checking = true
    var body: some View {
        HStack(spacing: 10) {
            Label("技术方案", systemImage: "doc.text").dboardFont(size: 12, weight: .medium)
            if let document = item.technicalPlan {
                Text(checking ? "核对中" : (document.scopeHash != item.executionScope || codeReviewReason != nil ? "待核对" : (document.updatedBy == "user" ? "已编辑" : "已准备")))
                    .dboardFont(size: 11).foregroundStyle(document.scopeHash == item.executionScope ? Color.secondary : .orange)
                Button("查看／编辑") { vm.openDemandEditor(.technicalPlan, item: item) }.controlSize(.small)
            } else {
                Text(item.technicalPlanReadError ?? "尚未准备").dboardFont(size: 11).foregroundStyle(.secondary)
            }
            Spacer()
            Button(item.technicalPlan == nil ? "复制方案指令" : "让 AI 核对更新") {
                do {
                    let latest = try DItemStore.currentRecord(id: item.id, at: cacheURL)
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(DboardAITaskContext.planInstruction(item: latest, cacheURL: cacheURL.path == CacheFile.path ? nil : cacheURL), forType: .string) {
                        vm.showFeedback("技术方案指令已复制")
                    }
                } catch { vm.flash(error.localizedDescription) }
            }.controlSize(.small).accessibilityIdentifier("demand-plan-copy-" + item.id)
        }
        .task(id: (item.technicalPlan?.revision ?? "") + item.executionScope) {
            checking = true
            codeReviewReason = await Task.detached(priority: .utility) {
                item.technicalPlan?.reviewReason(item: item,
                    codeRevision: DemandTechnicalPlan.currentCodeRevision(repositories: item.executionRepositories))
            }.value
            checking = false
        }
    }
}

struct DemandTechnicalPlanEditor: View {
    @EnvironmentObject private var vm: DBoardViewModel
    let itemID: String
    let cacheURL: URL
    let close: () -> Void
    @State private var original: DemandTechnicalPlan?
    @State private var markdown = ""
    @State private var editing = false
    @State private var message: String?
    @State private var reviewReason: String?
    private var draftKey: String { "dboard-plan-draft:" + itemID + ":" + (original?.revision ?? "none") }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(original?.title ?? "技术方案").dboardFont(size: 17, weight: .semibold)
                    .frame(maxWidth: .infinity, alignment: .leading).demandWindowDraggableHeader()
                Spacer()
                Picker("展示方式", selection: $editing) {
                    Text("预览").tag(false)
                    Text("编辑").tag(true)
                }.pickerStyle(.segmented).frame(width: 140)
            }
            if let reason = reviewReason {
                Label(reason, systemImage: "exclamationmark.circle").dboardFont(size: 12).foregroundStyle(.orange)
            }
            if editing {
                TextEditor(text: $markdown).dboardFont(size: 13).scrollContentBackground(.hidden)
                    .padding(10).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            } else {
                ScrollView {
                    DemandTechnicalPlanBody(markdown: markdown, root: PlanDrawing.root(cache: cacheURL, id: itemID))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let message { Text(message).dboardFont(size: 12).foregroundStyle(.orange) }
            HStack {
                Text("编辑草稿自动保存，关闭后可继续").dboardFont(size: 11).foregroundStyle(.secondary)
                Spacer()
                Button("关闭", action: close).keyboardShortcut(.cancelAction)
                Button("保存修改") { save() }.demandButtonStyle(.borderedProminent)
                    .disabled(original == nil || markdown.trimmed.isEmpty || markdown == original?.markdown)
                    .keyboardShortcut("s", modifiers: .command)
            }
        }.padding(24).frame(minWidth: 540, idealWidth: 680, maxWidth: .infinity, minHeight: 520, idealHeight: 650, maxHeight: .infinity)
        .onAppear { load() }
        .onChange(of: markdown) { _, value in
            if original != nil { UserDefaults.standard.set(value, forKey: draftKey) }
        }
    }
    private func load() {
        do {
            let item = try DItemStore.currentRecord(id: itemID, at: cacheURL)
            original = item.technicalPlan
            markdown = UserDefaults.standard.string(forKey: draftKey) ?? original?.markdown ?? ""
            DispatchQueue.global(qos: .utility).async {
                let reason = item.technicalPlan?.reviewReason(item: item,
                    codeRevision: DemandTechnicalPlan.currentCodeRevision(repositories: item.executionRepositories))
                DispatchQueue.main.async { reviewReason = reason }
            }
        } catch { message = error.localizedDescription }
    }
    private func save() {
        guard let value = original else { return }
        guard DItemStore.saveTechnicalPlan(id: itemID, markdown: markdown, expectedRevision: value.revision, at: cacheURL) else {
            message = "保存失败，草稿已保留；方案可能已被更新，请关闭后重新核对。"
            return
        }
        UserDefaults.standard.removeObject(forKey: draftKey)
        vm.reload()
        vm.showFeedback("技术方案已保存")
        close()
    }
}
