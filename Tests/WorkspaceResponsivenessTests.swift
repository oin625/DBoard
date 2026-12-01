import XCTest
import AppKit
import Combine
@testable import DBoard

final class WorkspaceResponsivenessTests: XCTestCase {
    @MainActor
    func testProfileSavedWorkspaceWithoutModifyingIt() throws {
        guard ProcessInfo.processInfo.environment["DBOARD_PROFILE_WORKSPACE"] == "1" else {
            throw XCTSkip("Opt in to read-only local workspace profiling")
        }
        let cache = URL(fileURLWithPath: CacheFile.path)
        let source = try String(contentsOf: cache, encoding: .utf8)
        func measure(_ name: String, _ action: () throws -> Void) rethrows {
            var times: [Double] = []
            for _ in 0..<3 {
                let start = ProcessInfo.processInfo.systemUptime
                try action()
                times.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            }
            print("WORKSPACE_PROFILE \(name) ms=\(times)")
        }
        let parsed = CacheParser.parse(content: source)
        measure("parse-all") { _ = CacheParser.parse(content: source) }
        let vm = DBoardViewModel(loadCache: false)
        vm.items = parsed.items
        measure("list-sort-and-filter") { _ = vm.visibleOpenDemands }
        measure("cycle-reconcile") { _ = DemandCycle.reconcile(source) }
        if let item = parsed.items.first(where: { $0.id == "D022" }) ?? parsed.items.first {
            try measure("read-single-record") { _ = try DItemStore.currentRecord(id: item.id, at: cache) }
        }
        let personal = try TryDisk.read(TryDisk.defaultURL)
        try measure("read-try") { _ = try TryDisk.read(TryDisk.defaultURL) }
        if let note = personal.entries.flatMap({ $0.learningNotes }).max(by: { $0.body.count < $1.body.count }) {
            let body = TryNotebookPresentation(note).body
            measure("render-longest-note chars=\(body.count)") {
                _ = TryNoteMarkup.attributed(body, font: NSFont.systemFont(ofSize: 14))
            }
        }
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), source)
    }

    private func fixture(_ action: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = root.appendingPathComponent("cache.md")
        try "## 🟡 重要\n### D001【fixture】原内容 #进行中\n".write(to: cache, atomically: true, encoding: .utf8)
        try action(cache)
    }

    @MainActor
    func testBackgroundRefreshDoesNotBlockUIWhileAWriterHoldsTheLock() throws {
        try fixture { cache in
            let writerReady = DispatchSemaphore(value: 0)
            let releaseWriter = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                _ = CacheFile.withLock(at: cache) {
                    writerReady.signal()
                    _ = releaseWriter.wait(timeout: .now() + 3)
                }
            }
            XCTAssertEqual(writerReady.wait(timeout: .now() + 2), .success)
            defer { releaseWriter.signal() }
            let vm = DBoardViewModel(loadCache: false)
            vm.reloadInBackground(at: cache)
            let responsive = expectation(description: "UI queue remains available")
            DispatchQueue.main.async { responsive.fulfill() }
            wait(for: [responsive], timeout: 0.5)
            XCTAssertTrue(vm.items.isEmpty)
            releaseWriter.signal()
            let loaded = expectation(description: "Latest data arrives after writer finishes")
            let token = vm.$items.dropFirst().sink { items in
                if items.first?.id == "D001" { loaded.fulfill() }
            }
            defer { token.cancel() }
            wait(for: [loaded], timeout: 2)
        }
    }

    @MainActor
    func testQueuedOldRefreshCannotOverwriteAnExplicitReloadAndUnchangedEventsDoNotRepublish() throws {
        try fixture { cache in
            let vm = DBoardViewModel(loadCache: false)
            vm.reloadInBackground(at: cache)
            // The old result is prepared, with its UI application still queued.
            let prepared = DispatchSemaphore(value: 0)
            vm.workspaceReadQueue.async { prepared.signal() }
            XCTAssertEqual(prepared.wait(timeout: .now() + 2), .success)
            try "## 🟡 重要\n### D002【fixture】较新的内容 #进行中\n".write(to: cache, atomically: true, encoding: .utf8)
            vm.markSelfWrite()
            vm.reload(at: cache)
            var publications = 0
            let token = vm.objectWillChange.sink { _ in publications += 1 }
            defer { token.cancel() }
            let oldApplied = expectation(description: "Queued UI work has drained")
            DispatchQueue.main.async { oldApplied.fulfill() }
            wait(for: [oldApplied], timeout: 2)
            XCTAssertEqual(vm.items.first?.id, "D002")
            XCTAssertEqual(publications, 0)
            vm.reloadInBackground(at: cache)
            let unchanged = expectation(description: "Unchanged refresh finishes")
            vm.workspaceReadQueue.async {
                DispatchQueue.main.async { unchanged.fulfill() }
            }
            wait(for: [unchanged], timeout: 2)
            XCTAssertEqual(publications, 0)
        }
    }

    func testCycleTransitionStillPersistsAndPublishesMatchingData() throws {
        try fixture { cache in
            let yesterday = DemandDates.today(on: Date().addingTimeInterval(-86_400))
            try ("## 🟡 重要\n### D001【fixture】按期开始 #待开始 📅" + yesterday + "\n")
                .write(to: cache, atomically: true, encoding: .utf8)
            let result = DBoardViewModel.readWorkspaceSnapshot(at: cache)
            XCTAssertTrue(result.started)
            XCTAssertFalse(result.failed)
            XCTAssertEqual(result.parsed.items.first?.status, .inProgress)
            XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), result.content)
        }
    }
}
