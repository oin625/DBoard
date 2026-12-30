import SwiftUI
import AppKit

struct DrawingLibraryEntry: Identifiable, Equatable {
    let url: URL
    let modifiedAt: Date
    var demandIDs: [String] = []
    var isInStorageDirectory = false
    var sourceLabel: String {
        ((isInStorageDirectory ? ["默认目录"] : []) + demandIDs.map { "需求 " + $0 }).joined(separator: " · ")
    }
    var id: String { url.path }
    var title: String { url.deletingPathExtension().lastPathComponent }
    var location: String {
        url.deletingLastPathComponent().path.replacingOccurrences(
            of: FileManager.default.homeDirectoryForCurrentUser.path + "/", with: "~/", options: .anchored)
    }
    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || (title + " " + location + " " + sourceLabel).range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

@MainActor
final class DrawingLibrary: ObservableObject {
    static let shared = DrawingLibrary()
    private var demandReferences: [DrawingDemandReference] = []
    private var catalogRevision = 0
    private static let directoryKey = "drawings.storageDirectory"
    nonisolated static var defaultStorageDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DBoard/WorkBrainDrawings", isDirectory: true)
    }
    @Published private(set) var storageDirectory: URL
    @Published private(set) var entries: [DrawingLibraryEntry] = []
    @Published private(set) var isLoading = false
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let path = defaults.string(forKey: Self.directoryKey), (path as NSString).isAbsolutePath {
            storageDirectory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        } else {
            storageDirectory = Self.defaultStorageDirectory
        }
        entries = Self.scopedCatalog(directory: storageDirectory, references: demandReferences)
    }

    @discardableResult
    func prepareStorageDirectory() throws -> URL {
        try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        return storageDirectory
    }

    func setStorageDirectory(_ url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let directory = url.standardizedFileURL.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults.set(directory.path, forKey: Self.directoryKey)
        storageDirectory = directory
        entries = Self.scopedCatalog(directory: storageDirectory, references: demandReferences)
    }

    func makeStorageDirectoryPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "更改画布默认存储位置"
        panel.prompt = "使用此目录"
        panel.directoryURL = storageDirectory
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        return panel
    }

    /// Opening an arbitrary file does not enroll it; only managed or demand-linked files appear.
    func remember(_ url: URL) {
        guard ExcalidrawDocument.handles(url) else { return }
        entries = Self.scopedCatalog(directory: storageDirectory, references: demandReferences)
    }

    @discardableResult
    func trash(_ entry: DrawingLibraryEntry) throws -> URL? {
        guard ExcalidrawDocument.handles(entry.url), entries.contains(where: { $0.id == entry.id }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let url = entry.url.standardizedFileURL.resolvingSymlinksInPath()
        guard url.path == entry.id,
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var trashedURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
        catalogRevision += 1
        entries = Self.scopedCatalog(directory: storageDirectory, references: demandReferences)
        return trashedURL as URL?
    }

    func refresh(sources: [DrawingDemandSource]? = nil) async {
        if let sources { demandReferences = DemandDrawingLinks.references(in: sources) }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        while true {
            let directory = storageDirectory
            let references = demandReferences
            let revision = catalogRevision
            let found = await Task.detached(priority: .utility) {
                Self.scopedCatalog(directory: directory, references: references)
            }.value
            // A directory/link change or deletion invalidates an in-flight discovery result.
            guard directory == storageDirectory, references == demandReferences, revision == catalogRevision else { continue }
            entries = found
            return
        }
    }

    nonisolated static func scopedCatalog(directory: URL, references: [DrawingDemandReference]) -> [DrawingLibraryEntry] {
        let root = directory.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        func isLocal(_ url: URL) -> Bool { url.pathComponents.starts(with: root) }
        let local = Self.localCatalog(in: [directory]).filter { isLocal($0.url) }
        let owners = Dictionary(grouping: references, by: { $0.url.standardizedFileURL.resolvingSymlinksInPath().path })
        return Self.catalog(paths: local.map(\.id) + references.map { $0.url.path }).map { entry in
            var entry = entry
            entry.isInStorageDirectory = isLocal(entry.url)
            entry.demandIDs = Set((owners[entry.id] ?? []).map(\.demandID)).sorted()
            return entry
        }
    }

    nonisolated static func localCatalog(in directories: [URL]) -> [DrawingLibraryEntry] {
        var paths: [String] = []
        for directory in directories {
            if let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
                                                         options: [.skipsHiddenFiles]) {
                for case let url as URL in files where ExcalidrawDocument.handles(url) { paths.append(url.path) }
            }
        }
        return catalog(paths: paths)
    }

    nonisolated static func catalog(paths: [String]) -> [DrawingLibraryEntry] {
        var seen = Set<String>()
        return paths.compactMap { path -> DrawingLibraryEntry? in
            let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
            guard ExcalidrawDocument.handles(url), seen.insert(url.path).inserted,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { return nil }
            return DrawingLibraryEntry(url: url, modifiedAt: values.contentModificationDate ?? .distantPast)
        }.sorted {
            if $0.modifiedAt != $1.modifiedAt { return $0.modifiedAt > $1.modifiedAt }
            return $0.id < $1.id
        }
    }
}

struct DrawingLibraryCard: View {
    let entry: DrawingLibraryEntry
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { ExcalidrawWindowManager.shared.open(entry.url) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "rectangle.and.pencil.and.ellipsis")
                        .font(.system(size: 26)).foregroundStyle(.secondary)
                        .frame(width: 48, height: 44)
                        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    Text(entry.title).dboardHeading(size: 13)
                        .lineLimit(2).truncationMode(.middle)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                    Text(entry.sourceLabel).dboardFont(size: 11).foregroundStyle(.secondary)
                        .lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(DBoardPlainButtonStyle())
                .help(entry.title + "\n" + entry.url.path)
                .accessibilityLabel("打开画布：" + entry.title)
                .accessibilityIdentifier("drawing-library-open-" + entry.id)
            HStack(spacing: 8) {
                Text(entry.modifiedAt, format: .dateTime.year().month().day())
                    .dboardFont(size: 11).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Button { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) } label: {
                    Image(systemName: "folder").frame(width: 24, height: 24)
                }.demandButtonStyle(.plain).help("在 Finder 中显示：" + entry.url.path)
                    .accessibilityLabel("在 Finder 中显示：" + entry.title)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).workspaceSurface()
            .contextMenu {
                Button("打开画布") { ExcalidrawWindowManager.shared.open(entry.url) }
                Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                Button("复制文件路径") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.url.path, forType: .string)
                }
                Divider()
                Button(role: .destructive, action: onDelete) {
                    Label("删除画布", systemImage: "trash")
                }.help("将画布文件移到废纸篓")
                    .accessibilityIdentifier("drawing-library-delete-" + entry.id)
            }
    }
}

enum DrawingLibrarySection: CaseIterable {
    case storage, demands

    var title: String { self == .storage ? "默认目录" : "需求画布" }
    var symbol: String { self == .storage ? "folder" : "link" }

    func entries(in entries: [DrawingLibraryEntry]) -> [DrawingLibraryEntry] {
        entries.filter { self == .storage ? $0.isInStorageDirectory : !$0.isInStorageDirectory }
    }
}

struct WorkspaceDrawings: View {
    let items: [DItem]
    @ObservedObject var archives: DemandArchiveStore
    var searchEnabled = true
    @ObservedObject private var library = DrawingLibrary.shared
    private var sources: [DrawingDemandSource] {
        DrawingDemandSource.sources(items: items + archives.records.map(\.item),
            artifacts: URL(fileURLWithPath: CacheFile.path).deletingLastPathComponent()
                .appendingPathComponent("dboard-artifacts", isDirectory: true))
            .filter { $0.markdown.localizedCaseInsensitiveContains(".excalidraw") }
    }
    @State private var search = ""
    @State private var searchRequest: UUID?
    @FocusState private var searchFocused: Bool
    @State private var storageError: String?
    private var filtered: [DrawingLibraryEntry] { library.entries.filter { $0.matches(search) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("画布").dboardHeading(size: 20)
                    Text("\(library.entries.count) 个绘图 · 默认目录优先 · 组内按修改时间排序")
                        .dboardFont(size: 12).foregroundStyle(.secondary)
                }
                Spacer()
                Button { ExcalidrawWindowManager.shared.newDrawing() } label: {
                    Label("新建画布", systemImage: "plus")
                }.demandButtonStyle(.plain)
                Button { ExcalidrawWindowManager.shared.chooseFile() } label: {
                    Label("打开绘图…", systemImage: "folder")
                }.demandButtonStyle(.plain)
                Button { Task { await library.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                }.demandButtonStyle(.plain).help("刷新画布列表").disabled(library.isLoading)
            }
            if searchRequest != nil {
                HStack {
                    TextField("搜索名称、需求编号或保存位置", text: $search)
                        .textFieldStyle(.roundedBorder).accessibilityIdentifier("drawing-library-search")
                        .pageSearchFocus($searchFocused, request: searchRequest)
                    PageSearchCloseButton(close: closeSearch)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("默认存储位置").dboardHeading(size: 13)
                Text(library.storageDirectory.path).dboardFont(size: 12).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("drawing-storage-directory")
                HStack(spacing: 12) {
                    Button {
                        do {
                            let directory = try library.prepareStorageDirectory()
                            if !NSWorkspace.shared.open(directory) { storageError = "无法在 Finder 中打开画布目录。" }
                        } catch { storageError = error.localizedDescription }
                    } label: { Label("打开目录", systemImage: "folder") }
                        .demandButtonStyle(.plain)
                    Button { chooseStorageDirectory() } label: {
                        Label("更改默认目录…", systemImage: "folder.badge.gearshape")
                    }.demandButtonStyle(.plain).accessibilityIdentifier("drawing-storage-change")
                }
                Text("新画布首次保存默认使用此目录，可填写文件名；之后 ⌘S 保存到该画布文件。")
                    .dboardFont(size: 12).foregroundStyle(.secondary)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).workspaceSurface()
            Text("仅展示默认目录内的画布，以及需求（含已完成和本机归档）正文引用的画布。")
                .dboardFont(size: 12).foregroundStyle(.secondary)
            if library.isLoading { ProgressView("正在查找画布…").controlSize(.small) }
            if filtered.isEmpty && !library.isLoading {
                VStack(spacing: 8) {
                    Image(systemName: "rectangle.and.pencil.and.ellipsis").font(.system(size: 28))
                    Text(search.isEmpty ? "还没有找到已保存的画布" : "没有匹配的画布").dboardHeading(size: 15)
                    Text(search.isEmpty ? "将画布保存到默认目录，或在需求正文中引用 .excalidraw 文件。" : "试试其他名称、需求编号或目录关键词。")
                        .dboardFont(size: 12)
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(28).workspaceSurface()
            }
            ForEach(DrawingLibrarySection.allCases, id: \.self) { section in
                let entries = section.entries(in: filtered)
                if !entries.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Label(section.title, systemImage: section.symbol).dboardHeading(size: 13)
                            Text("\(entries.count)").dboardFont(size: 12).foregroundStyle(.secondary)
                        }.accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 12)],
                                  alignment: .leading, spacing: 12) {
                            ForEach(entries) { entry in
                                DrawingLibraryCard(entry: entry) {
                                    do { try library.trash(entry) }
                                    catch { storageError = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
            }
        }.padding(20)
            .pageSearchKeys(enabled: searchEnabled, routedByWindow: true, isOpen: searchRequest != nil,
                            open: { searchRequest = UUID() }, close: closeSearch)
            .onChange(of: searchEnabled) { _, active in if !active { closeSearch() } }
            .task(id: sources) { await library.refresh(sources: sources) }
            .alert("画布操作失败", isPresented: Binding(
                get: { storageError != nil }, set: { if !$0 { storageError = nil } })) {
                Button("好", role: .cancel) { storageError = nil }
            } message: { Text(storageError ?? "") }
    }

    private func closeSearch() {
        searchFocused = false
        search = ""
        searchRequest = nil
    }

    private func chooseStorageDirectory() {
        let panel = library.makeStorageDirectoryPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try library.setStorageDirectory(url)
            Task { await library.refresh() }
        } catch { storageError = error.localizedDescription }
    }
}
