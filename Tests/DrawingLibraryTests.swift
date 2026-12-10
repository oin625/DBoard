import XCTest
import AppKit
@testable import DBoard

final class DrawingLibraryTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("DrawingLibraryTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func drawing(_ name: String, in folder: URL, modifiedAt: Date) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let scene = ExcalidrawDocument().original
        try JSONSerialization.data(withJSONObject: scene).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
        return url
    }

    @MainActor
    func testSavePanelDefaultsToLocalDirectoryAndRemembersCustomStorageAfterRestart() throws {
        _ = NSApplication.shared
        let suite = "DrawingLibraryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = DrawingLibrary(defaults: defaults)
        let expected = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DBoard/WorkBrainDrawings")
        XCTAssertEqual(library.storageDirectory.path, expected.path)
        let panel = try ExcalidrawWindowController.makeSavePanel(library: library)
        XCTAssertEqual(panel.directoryURL?.path, expected.path)
        // A previous save panel's browsing location must not override the configured directory.
        let other = try directory()
        panel.directoryURL = other
        XCTAssertEqual(try ExcalidrawWindowController.makeSavePanel(library: library).directoryURL?.path, expected.path)

        let custom = other.appendingPathComponent("我的画布", isDirectory: true)
        try library.setStorageDirectory(custom)
        let restarted = DrawingLibrary(defaults: defaults)
        let nextPanel = try ExcalidrawWindowController.makeSavePanel(library: restarted)
        let canonical = custom.resolvingSymlinksInPath()
        XCTAssertEqual(restarted.storageDirectory.path, canonical.path)
        XCTAssertEqual(nextPanel.directoryURL?.path, canonical.path)
        let chooser = restarted.makeStorageDirectoryPanel()
        XCTAssertEqual(chooser.directoryURL?.path, canonical.path)
        XCTAssertTrue(chooser.canChooseDirectories)
        XCTAssertFalse(chooser.canChooseFiles)
        XCTAssertFalse(chooser.allowsMultipleSelection)
        XCTAssertTrue(FileManager.default.fileExists(atPath: canonical.path))
        let document = ExcalidrawDocument()
        let destination = try XCTUnwrap(nextPanel.directoryURL).appendingPathComponent(nextPanel.nameFieldStringValue)
        let snapshot = String(decoding: try JSONSerialization.data(withJSONObject: document.original), as: UTF8.self)
        XCTAssertTrue(try document.save(snapshot: snapshot, to: destination))
        XCTAssertEqual(document.url.deletingLastPathComponent().path, canonical.path)
        XCTAssertFalse(document.isUntitled)
    }

    @MainActor
    func testCanvasSaveDirectoryIsLocalToItsWindowAndDoesNotChangeDefault() throws {
        _ = NSApplication.shared
        let suite = "DrawingLibraryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = DrawingLibrary(defaults: defaults)
        let configured = try directory(), selected = try directory()
        try library.setStorageDirectory(configured)
        let sharedBefore = DrawingLibrary.shared.storageDirectory
        let controller = ExcalidrawWindowController(document: ExcalidrawDocument(), activates: false)
        let other = ExcalidrawWindowController(document: ExcalidrawDocument(), activates: false)
        defer { controller.window.close(); other.window.close() }

        try controller.selectSaveDirectory(selected)
        let canonical = selected.resolvingSymlinksInPath()
        XCTAssertEqual(controller.saveDirectory, canonical)
        XCTAssertEqual(try controller.makeDocumentSavePanel(library: library).directoryURL?.path, canonical.path)
        XCTAssertNil(other.saveDirectory)
        XCTAssertEqual(try other.makeDocumentSavePanel(library: library).directoryURL?.path, configured.resolvingSymlinksInPath().path)
        XCTAssertEqual(library.storageDirectory, configured.resolvingSymlinksInPath())
        XCTAssertEqual(DrawingLibrary(defaults: defaults).storageDirectory, library.storageDirectory)
        XCTAssertEqual(DrawingLibrary.shared.storageDirectory, sharedBefore)

        XCTAssertThrowsError(try controller.selectSaveDirectory(URL(string: "https://example.com/drawings")!))
        XCTAssertEqual(controller.saveDirectory, canonical)
        let file = try drawing("原绘图.excalidraw", in: configured, modifiedAt: Date())
        XCTAssertThrowsError(try controller.selectSaveDirectory(file))
        XCTAssertEqual(controller.saveDirectory, canonical)
        let existing = ExcalidrawWindowController(document: try ExcalidrawDocument(url: file), activates: false)
        defer { existing.window.close() }
        try existing.selectSaveDirectory(selected)
        let panel = try existing.makeDocumentSavePanel(library: library)
        XCTAssertEqual(panel.directoryURL?.path, canonical.path)
        XCTAssertEqual(panel.nameFieldStringValue, "原绘图.excalidraw")
    }

    @MainActor
    func testCustomDirectoryDiscoversUnindexedDrawingsAndRejectsInvalidLocations() throws {
        let suite = "DrawingLibraryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = try directory()
        let nested = folder.appendingPathComponent("架构")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let file = try drawing("流程.excalidraw", in: nested, modifiedAt: Date())
        let before = try Data(contentsOf: file)
        let library = DrawingLibrary(defaults: defaults)
        try library.setStorageDirectory(folder)
        XCTAssertEqual(library.entries.map(\.id), [file.resolvingSymlinksInPath().path])
        XCTAssertEqual(DrawingLibrary(defaults: defaults).entries, library.entries)
        XCTAssertEqual(DrawingLibrary.localCatalog(in: [folder, folder]).count, 1)
        XCTAssertThrowsError(try library.setStorageDirectory(file))
        XCTAssertThrowsError(try library.setStorageDirectory(URL(string: "https://example.com/drawings")!))
        XCTAssertEqual(library.storageDirectory.path, folder.resolvingSymlinksInPath().path)
        XCTAssertEqual(DrawingLibrary(defaults: defaults).storageDirectory, library.storageDirectory)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    @MainActor
    func testTrashRemovesLocalAndDemandDrawingsAndRestoreRetainsDemandLinks() async throws {
        let managed = try directory(), artifacts = try directory()
        let local = try drawing("本地删除测试.excalidraw", in: managed, modifiedAt: Date())
        let linked = try drawing("需求删除测试.excalidraw", in: artifacts, modifiedAt: Date())
        let unrelated = try drawing("未引用图源.excalidraw", in: artifacts, modifiedAt: Date())
        let unrelatedData = try Data(contentsOf: unrelated)
        let linkedData = try Data(contentsOf: linked)
        let suite = "DrawingLibraryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = DrawingLibrary(defaults: defaults)
        try library.setStorageDirectory(managed)
        let sources = ["D021", "D024"].map {
            DrawingDemandSource(demandID: $0, markdown: "[图源](<" + linked.path + ">)", baseDirectory: artifacts)
        }
        await library.refresh(sources: sources)
        let localEntry = try XCTUnwrap(library.entries.first { $0.id == local.resolvingSymlinksInPath().path })
        let linkedEntry = try XCTUnwrap(library.entries.first { $0.id == linked.resolvingSymlinksInPath().path })
        XCTAssertEqual(linkedEntry.demandIDs, ["D021", "D024"])

        let trashedLocal = try XCTUnwrap(library.trash(localEntry))
        addTeardownBlock { try? FileManager.default.removeItem(at: trashedLocal) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
        XCTAssertEqual(library.entries, [linkedEntry])
        let trashedLinked = try XCTUnwrap(library.trash(linkedEntry))
        addTeardownBlock { try? FileManager.default.removeItem(at: trashedLinked) }
        XCTAssertEqual(try Data(contentsOf: trashedLinked), linkedData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: linked.path))
        XCTAssertTrue(library.entries.isEmpty)
        XCTAssertThrowsError(try library.trash(linkedEntry))
        await library.refresh(sources: sources)
        XCTAssertTrue(library.entries.isEmpty, "Deleted demand references must not re-enroll missing files")
        XCTAssertEqual(try Data(contentsOf: unrelated), unrelatedData)
        XCTAssertEqual(DrawingLibrary(defaults: defaults).storageDirectory, managed.resolvingSymlinksInPath())

        try FileManager.default.moveItem(at: trashedLinked, to: linked)
        await library.refresh()
        XCTAssertEqual(library.entries, [linkedEntry], "Restoring the file should retain its demand ownership")
        let unlisted = DrawingLibraryEntry(url: unrelated.resolvingSymlinksInPath(), modifiedAt: Date())
        XCTAssertThrowsError(try library.trash(unlisted))
        XCTAssertEqual(try Data(contentsOf: unrelated), unrelatedData)
        XCTAssertEqual(library.entries, [linkedEntry])
    }

    func testCatalogDeduplicatesAliasesIgnoresMissingFilesAndSortsByModification() throws {
        let folder = try directory()
        let old = try drawing("old.excalidraw", in: folder, modifiedAt: Date(timeIntervalSince1970: 100))
        let new = try drawing("new.EXCALIDRAW", in: folder, modifiedAt: Date(timeIntervalSince1970: 200))
        let alias = folder.appendingPathComponent("alias.excalidraw")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: old)
        let unrelated = try drawing("other.json", in: folder, modifiedAt: Date(timeIntervalSince1970: 300))
        let subfolder = folder.appendingPathComponent("folder.excalidraw")
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
        let before = try Data(contentsOf: old)
        let entries = DrawingLibrary.catalog(paths: [old.path, old.path, alias.path, new.path, unrelated.path,
                                                    subfolder.path, folder.appendingPathComponent("missing.excalidraw").path])
        XCTAssertEqual(entries.map(\.url), [new, old].map { $0.resolvingSymlinksInPath() })
        XCTAssertEqual(try Data(contentsOf: old), before, "Listing must not rewrite drawing files")
    }

    func testSearchMatchesNameAndDirectoryWithoutCaseOrAccentSensitivity() throws {
        let folder = try directory().appendingPathComponent("架构分析")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let url = try drawing("AUDI-Café.excalidraw", in: folder, modifiedAt: Date())
        let entry = try XCTUnwrap(DrawingLibrary.catalog(paths: [url.path]).first)
        XCTAssertTrue(entry.matches(" audi-cafe "))
        XCTAssertTrue(entry.matches("架构分析"))
        XCTAssertTrue(entry.matches("  "))
        XCTAssertFalse(entry.matches("没有的画布"))
    }

    @MainActor
    func testOldDiscoveryCacheAndOpenedExternalFilesDoNotEnrollDrawings() throws {
        let folder = try directory()
        let outside = try directory()
        let suite = "DrawingLibraryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let managed = try drawing("技术流程.excalidraw", in: folder, modifiedAt: Date())
        let foreign = try drawing("散落的画布.excalidraw", in: outside, modifiedAt: Date())
        let before = try Data(contentsOf: foreign)
        defaults.set([foreign.path], forKey: "drawings.knownPaths")
        let library = DrawingLibrary(defaults: defaults)
        try library.setStorageDirectory(folder)
        library.remember(managed)
        library.remember(foreign)
        library.remember(URL(string: "https://example.com/web.excalidraw")!)
        XCTAssertEqual(library.entries.map(\.id), [managed.resolvingSymlinksInPath().path])
        XCTAssertEqual(DrawingLibrary(defaults: defaults).entries, library.entries)
        XCTAssertEqual(try Data(contentsOf: foreign), before)
        try FileManager.default.removeItem(at: managed)
        XCTAssertTrue(DrawingLibrary(defaults: defaults).entries.isEmpty)
    }

    func testScopedCatalogIncludesOnlyDefaultDirectoryAndExplicitDemandLinks() throws {
        let managed = try directory()
        let artifacts = try directory()
        let linked = try drawing("有效图源.excalidraw", in: artifacts, modifiedAt: Date(timeIntervalSince1970: 200))
        let local = try drawing("本地画布.excalidraw", in: managed, modifiedAt: Date(timeIntervalSince1970: 100))
        let legacy = try drawing("未引用的旧版.excalidraw", in: artifacts, modifiedAt: Date())
        let linkedBefore = try Data(contentsOf: linked)
        let sources = [DrawingDemandSource(demandID: "D021", markdown:
            "[可编辑图源](<" + linked.path + ">)\n[同一图源](" + linked.absoluteString + ")\n"
                + "[在线图源](https://example.com/map.excalidraw)\n旧版本：" + legacy.path,
            baseDirectory: artifacts),
            DrawingDemandSource(demandID: "D022", markdown: "[复用](<" + linked.path + ">)", baseDirectory: artifacts)]
        let references = DemandDrawingLinks.references(in: sources)
        XCTAssertEqual(references.count, 2)
        let entries = DrawingLibrary.scopedCatalog(directory: managed, references: references)
        XCTAssertEqual(entries.map(\.id), [linked, local].map { $0.resolvingSymlinksInPath().path })
        XCTAssertEqual(entries[0].demandIDs, ["D021", "D022"])
        XCTAssertFalse(entries[0].isInStorageDirectory)
        XCTAssertTrue(entries[0].matches("D022"))
        XCTAssertTrue(entries[1].isInStorageDirectory)
        XCTAssertTrue(entries[1].demandIDs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: linked), linkedBefore)
        // A symlink in the managed folder does not enroll an unreferenced external file.
        try FileManager.default.createSymbolicLink(at: managed.appendingPathComponent("别名.excalidraw"), withDestinationURL: legacy)
        XCTAssertEqual(DrawingLibrary.scopedCatalog(directory: managed, references: []).map(\.id), [local.resolvingSymlinksInPath().path])
    }

    @MainActor
    func testChangingDirectoryAndRemovingDemandLinkDropsUnmanagedDrawings() async throws {
        let first = try directory(), second = try directory(), outside = try directory()
        let old = try drawing("旧目录.excalidraw", in: first, modifiedAt: Date())
        let new = try drawing("新目录.excalidraw", in: second, modifiedAt: Date())
        let demand = try drawing("需求图源.excalidraw", in: outside, modifiedAt: Date())
        let suite = "DrawingLibraryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = DrawingLibrary(defaults: defaults)
        try library.setStorageDirectory(first)
        let source = DrawingDemandSource(demandID: "D024", markdown: "[图源](<" + demand.path + ">)", baseDirectory: outside)
        await library.refresh(sources: [source])
        XCTAssertEqual(Set(library.entries.map(\.id)), Set([old, demand].map { $0.resolvingSymlinksInPath().path }))
        try library.setStorageDirectory(second)
        await library.refresh()
        XCTAssertEqual(Set(library.entries.map(\.id)), Set([new, demand].map { $0.resolvingSymlinksInPath().path }))
        await library.refresh(sources: [])
        XCTAssertEqual(library.entries.map(\.id), [new.resolvingSymlinksInPath().path])
    }

    func testPresentationGroupsPutStorageFirstWithoutDuplicatingDemandLinkedLocalDrawing() {
        let local = DrawingLibraryEntry(url: URL(fileURLWithPath: "/drawings/local.excalidraw"),
            modifiedAt: Date(timeIntervalSince1970: 100), demandIDs: ["D024"], isInStorageDirectory: true)
        let newerDemand = DrawingLibraryEntry(url: URL(fileURLWithPath: "/demands/new.excalidraw"),
            modifiedAt: Date(timeIntervalSince1970: 300), demandIDs: ["D021"])
        let olderDemand = DrawingLibraryEntry(url: URL(fileURLWithPath: "/demands/old.excalidraw"),
            modifiedAt: Date(timeIntervalSince1970: 200), demandIDs: ["D022"])
        let entries = [newerDemand, olderDemand, local]
        let groups = DrawingLibrarySection.allCases.map { $0.entries(in: entries) }
        XCTAssertEqual(groups, [[local], [newerDemand, olderDemand]],
            "Storage is shown first even when demand drawings are newer; group order preserves modification sorting")
        XCTAssertEqual(groups.flatMap { $0 }.map(\.id).count, Set(entries.map(\.id)).count)
        let matches = entries.filter { $0.matches("D024") }
        XCTAssertEqual(DrawingLibrarySection.storage.entries(in: matches), [local])
        XCTAssertTrue(DrawingLibrarySection.demands.entries(in: matches).isEmpty)
    }

    func testArchivedTechnicalPlanAndPromptLinksResolveToDemandArtifactDirectory() throws {
        let artifacts = try directory()
        var block = ["### D777【】归档需求 #已完成 ✅2026-12-07",
                     "- **提示词**：", "    [资料图源](docs/material.excalidraw)"]
        let plan = DemandTechnicalPlan(title: "技术方案", markdown: "[可编辑图源](<docs/带 空格.excalidraw>)",
            projects: [], scopeHash: String(repeating: "0", count: 64), codeRevision: nil,
            updatedAt: "2026-12-07", updatedBy: "ai")
        try DemandTechnicalPlan.set(&block, value: plan)
        let archived = try XCTUnwrap(DemandArchive.parse("## 🟡\n" + block.joined(separator: "\n")).first)
        let sources = DrawingDemandSource.sources(items: [archived.item], artifacts: artifacts)
        let references = DemandDrawingLinks.references(in: sources)
        XCTAssertEqual(Set(references.map { $0.url.path }), Set(["material.excalidraw", "带 空格.excalidraw"].map {
            artifacts.appendingPathComponent("D777/docs/" + $0).resolvingSymlinksInPath().path
        }))
        XCTAssertTrue(references.allSatisfy { $0.demandID == "D777" })
    }
}
