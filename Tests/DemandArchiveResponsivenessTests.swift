import XCTest
import SwiftUI
import AppKit
@testable import DBoard

final class DemandArchiveResponsivenessTests: XCTestCase {
    @MainActor
    func testProfileLocalArchiveWithoutWritingUserData() throws {
        guard let directory = ProcessInfo.processInfo.environment["DBOARD_PROFILE_ARCHIVES"] else {
            throw XCTSkip("仅在显式指定本机归档目录时运行只读性能诊断")
        }
        let root = URL(fileURLWithPath: directory)
        let start = ProcessInfo.processInfo.systemUptime
        let store = DemandArchiveStore(cache: root.appendingPathComponent("dboard-archive-cache.md"),
            journalURL: root.appendingPathComponent("dboard-archive-journal.json"), allowsRemote: false)
        let initialized = ProcessInfo.processInfo.systemUptime - start
        var loads: [Double] = []
        for _ in 0..<5 {
            let t = ProcessInfo.processInfo.systemUptime
            store.reloadLocal()
            loads.append(ProcessInfo.processInfo.systemUptime - t)
        }
        let t = ProcessInfo.processInfo.systemUptime
        var count = 0
        for _ in 0..<10 {
            count += DemandCompletedCatalog.entries(current: [], archived: store.records).count
            for record in store.records { _ = record.id }
        }
        print("ARCHIVE_PROFILE records=\(store.records.count) init_ms=\(initialized * 1000) reload_ms=\(loads.map { $0 * 1000 }) catalog10_ms=\((ProcessInfo.processInfo.systemUptime - t) * 1000) count=\(count)")
    }

    @MainActor
    private func awaitIdle(_ store: DemandArchiveStore, timeout: TimeInterval = 3) {
        let end = Date().addingTimeInterval(timeout)
        while (store.localReadPending || store.loading) && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        XCTAssertFalse(store.localReadPending)
        XCTAssertFalse(store.loading)
    }

    private func fixtureCache(_ directory: URL, id: String = "D001", title: String = "归档", padding: Int = 0) throws -> URL {
        let cache = directory.appendingPathComponent("archive.md")
        let notes = String(repeating: "    - 11.24: 归档历史明细，保留已有成果和实际核验结果。\n", count: padding)
        try ("### " + id + "【fixture】" + title + " #已完成 ✅2026-11-24\n- **描述**：测试归档\n- **进度**：\n" + notes)
            .write(to: cache, atomically: true, encoding: .utf8)
        return cache
    }

    @MainActor
    func testColdLoadReturnsImmediatelyAndRepeatedVisitsDoNotRepublish() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = try fixtureCache(directory, padding: 4000)
        let start = ProcessInfo.processInfo.systemUptime
        let store = DemandArchiveStore(cache: cache, journalURL: directory.appendingPathComponent("journal.json"))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.02, "Cold navigation must enqueue work and return")
        awaitIdle(store)
        XCTAssertEqual(store.records.first?.item.id, "D001")
        var publications = 0
        let token = store.objectWillChange.sink { publications += 1 }
        defer { token.cancel() }
        for _ in 0..<20 { store.loadLocalIfNeeded() }
        awaitIdle(store)
        XCTAssertEqual(publications, 0, "Unchanged visits must not rebuild the page")
        _ = try fixtureCache(directory, id: "D002", title: "改动之后")
        store.loadLocalIfNeeded()
        awaitIdle(store)
        XCTAssertEqual(store.records.first?.item.id, "D002")
        XCTAssertGreaterThan(publications, 0)
    }

    @MainActor
    func testNewLocalMutationCannotBeOverwrittenByQueuedRead() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = try fixtureCache(directory)
        let store = DemandArchiveStore(cache: cache, journalURL: directory.appendingPathComponent("journal.json"), allowsRemote: false)
        _ = try fixtureCache(directory, id: "D002", padding: 3000)
        store.loadLocalIfNeeded()
        _ = try fixtureCache(directory, id: "D003", title: "用户最新修改")
        store.reloadLocal()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        XCTAssertEqual(store.records.first?.item.id, "D003")
        XCTAssertEqual(store.records.first?.item.displayTitle, "用户最新修改")
        XCTAssertEqual(store.records.first?.id, ContentRevision.hash(store.records.first!.block.joined(separator: "\n")))
    }

    private final class RemoteProbe: @unchecked Sendable {
        let lock = NSLock()
        var reads = 0
        var fail = false
        let content: String
        init(content: String) { self.content = content }
        func read() throws -> String {
            lock.lock()
            reads += 1
            let failing = fail
            lock.unlock()
            if failing { throw DemandArchive.ReadError.remote }
            return content
        }
    }

    @MainActor
    func testAutomaticRefreshIsThrottledManualRefreshStillWorksAndFailureKeepsCache() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = try fixtureCache(directory)
        let probe = RemoteProbe(content: try String(contentsOf: cache, encoding: .utf8))
        let store = DemandArchiveStore(cache: cache, journalURL: directory.appendingPathComponent("journal.json"), remoteReader: probe.read)
        awaitIdle(store)
        let now = Date()
        store.refreshIfNeeded(now: now)
        awaitIdle(store)
        for i in 1...20 { store.refreshIfNeeded(now: now.addingTimeInterval(Double(i))) }
        awaitIdle(store)
        XCTAssertEqual(probe.reads, 1)
        store.refresh(now: now.addingTimeInterval(21))
        awaitIdle(store)
        XCTAssertEqual(probe.reads, 2)
        let before = try Data(contentsOf: cache)
        probe.lock.lock(); probe.fail = true; probe.lock.unlock()
        store.refresh(now: now.addingTimeInterval(22))
        awaitIdle(store)
        XCTAssertNotNil(store.error)
        XCTAssertEqual(store.records.first?.item.id, "D001")
        XCTAssertEqual(try Data(contentsOf: cache), before)
    }
}
