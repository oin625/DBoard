import XCTest
import SwiftUI
import AppKit
@testable import DBoard

final class DemandBranchTableTests: XCTestCase {
    private func item(project: String = "tmallycweb；canary；promotioncenter；audi",
                      branch: String? = "tmallycweb:feature/d026-crm-crowd-selector；canary:feature/d026-crm-crowd；promotioncenter:feature/d026-crm-crowd；audi:feature/d026-crm-crowd") -> DItem {
        DItem(id: "D026", project: project, title: "", headerTitle: "营销人群切换",
              status: .inProgress, priority: .p1, deadline: nil, branch: branch,
              startDate: nil, milestones: [])
    }

    private func environmentFixture() throws -> DItem {
        var value = item()
        value.executionRepositories = [
            .init(path: "/work/tmallycweb/D026", branch: "feature/d026-crm-crowd-selector", name: "tmallycweb"),
            .init(path: "/work/canary/D026", branch: "feature/d026-crm-crowd", name: "canary"),
            .init(path: "/work/promotioncenter/D026", branch: "feature/d026-crm-crowd", name: "promotioncenter"),
            .init(path: "/work/audi/D026", branch: "feature/d026-crm-crowd", name: "audi")
        ]
        value.environmentRepositories = [
            .init(path: "/work/canary/D026-pre", branch: "integration/D026-pre-new", role: "integration", name: "canary", targetBranch: "pre-new"),
            .init(path: "/work/tmallycweb/D026-pre", branch: "feature/merge-pre-1211", role: "integration", name: "tmallycweb"),
            .init(path: "/work/promotioncenter/D026-pre", branch: "feature/merge-pre-1214", role: "integration", name: "promotioncenter"),
            .init(path: "/work/audi/D026-pre", branch: "merge_pre", role: "integration", name: "audi")
        ]
        let metadata = try JSONSerialization.data(withJSONObject: [
            "repositories": value.executionRepositories.map { ["path": $0.path, "branch": $0.branch, "name": $0.name!] },
            "environment_repositories": value.environmentRepositories.map {
                var row = ["path": $0.path, "branch": $0.branch, "role": $0.role!, "name": $0.name!]
                row["target_branch"] = $0.targetBranch
                return row
            }
        ])
        let block = ["### D026【canary】营销人群切换 #进行中",
                     "- **项目**：" + value.project, "- **分支**：" + value.branch!,
                     "<!-- dboard-ai-feedback:v1:" + metadata.base64EncodedString() + " -->"]
        let parsed = try XCTUnwrap(CacheParser.parse(content: "## 🟡 重要\n" + block.joined(separator: "\n")).items.first)
        XCTAssertEqual(parsed.environmentRepositories, value.environmentRepositories)
        XCTAssertEqual(parsed.executionRepositories, value.executionRepositories)
        return parsed
    }

    func testEnvironmentBranchesJoinTheirDevelopmentProjectsInDeclaredOrder() throws {
        let value = try environmentFixture()
        let rows = DemandBranchTableData.rows(for: value)
        XCTAssertEqual(rows.map(\.project), ["tmallycweb", "canary", "promotioncenter", "audi"])
        XCTAssertEqual(rows.map(\.development), ["feature/d026-crm-crowd-selector", "feature/d026-crm-crowd",
                                                 "feature/d026-crm-crowd", "feature/d026-crm-crowd"])
        XCTAssertEqual(rows.map(\.environment), ["feature/merge-pre-1211", "pre-new",
                                                "feature/merge-pre-1214", "merge_pre"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 4)
    }

    func testManualBranchesRemainVisibleAndMissingValuesAreNotInvented() {
        var value = item(project: "ultra；tesla", branch: "ultra：feature/new")
        value.executionRepositories = [.init(path: "/old/ultra", branch: "feature/old")]
        XCTAssertEqual(DemandBranchTableData.rows(for: value), [
            .init(id: "ultra", project: "ultra", development: "feature/new", environment: nil, environmentRole: nil),
            .init(id: "tesla", project: "tesla", development: nil, environment: nil, environmentRole: nil)
        ])
        value = item(project: "ultra", branch: "feature/single")
        XCTAssertEqual(DemandBranchTableData.rows(for: value).first?.development, "feature/single")
        value = item(project: "ultra", branch: nil)
        value.environmentRepositories = [.init(path: "/work/ultra-pre", branch: "pre-new", role: "integration")]
        let environmentOnly = DemandBranchTableData.rows(for: value)
        XCTAssertEqual(environmentOnly.count, 1)
        XCTAssertNil(environmentOnly[0].development)
        XCTAssertEqual(environmentOnly[0].environment, "pre-new")
        XCTAssertTrue(environmentOnly[0].localOnly)
        value = item(project: "ultra", branch: "feature/raw")
        XCTAssertEqual(DemandBranchTableData.rows(for: value).first?.development, "feature/raw")
    }

    func testReleaseAndUnattributedBranchesKeepTheirMeaning() throws {
        var value = item(project: "", branch: "feature/unknown")
        XCTAssertEqual(DemandBranchTableData.rows(for: value).first?.project, "feature/unknown")
        value = item(project: "ultra", branch: "feature/source")
        value.environmentRepositories = [.init(path: "/work/ultra-release", branch: "release/1.0", role: "release",
                                               gitCommonDir: "/work/ultra/.git")]
        let row = try XCTUnwrap(DemandBranchTableData.rows(for: value).first)
        XCTAssertEqual(row.environmentLabel, "发布分支")
        XCTAssertEqual(row.environment, "release/1.0")
        XCTAssertEqual(row.project, "ultra")
    }

    func testCommaSeparatedLegacyProjectSplitsIntoPerRepositoryRows() {
        // 历史标题【ultra,audi】用逗号分隔，不应再出现整串「ultra,audi 未记录」的假行。
        let value = item(project: "ultra,audi",
                         branch: "ultra:feature/d028-canal-alert-governance；audi:feature/d028-canal-alert-governance")
        let rows = DemandBranchTableData.rows(for: value)
        XCTAssertEqual(rows.map(\.project), ["ultra", "audi"])
        XCTAssertEqual(rows.map(\.development),
                       ["feature/d028-canal-alert-governance", "feature/d028-canal-alert-governance"])
        XCTAssertEqual(DemandRepositoryEntries.parse("ultra，audi；canary,tesla"),
                       ["ultra", "audi", "canary", "tesla"])
    }

    @MainActor
    func testRealDoubleClickCopiesOnlyTheCompleteBranchToAnIsolatedPasteboard() throws {
        let value = try environmentFixture()
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        clipboard.setString("原有剪贴板内容", forType: .string)
        let vm = DBoardViewModel(loadCache: false)
        var messages: [(String, Bool)] = []
        let window = host(DemandBranchTable(rows: DemandBranchTableData.rows(for: value), pasteboard: clipboard,
                                            feedback: { messages.append(($0, $1)) })
            .environmentObject(vm).environmentObject(ThemeManager.shared).environmentObject(FontManager.shared),
                          width: 650, height: 340)
        defer { window.close() }
        let development = try target("demand-branch-development-tmallycweb", window)
        let environment = try target("demand-branch-environment-canary", window)
        click(window, at: center(development, in: window))
        XCTAssertEqual(clipboard.string(forType: .string), "原有剪贴板内容")
        XCTAssertTrue(messages.isEmpty)
        doubleClick(window, at: center(development, in: window))
        XCTAssertEqual(clipboard.string(forType: .string), "feature/d026-crm-crowd-selector")
        doubleClick(window, at: center(environment, in: window))
        XCTAssertEqual(clipboard.string(forType: .string), "pre-new")
        XCTAssertEqual(messages.count, 2)
        XCTAssertTrue(messages.allSatisfy { !$0.1 })
        XCTAssertNil(vm.feedback)
    }

    @MainActor
    func testTableRendersAtDetailWidthsAndInDarkAppearance() throws {
        guard let directory = ProcessInfo.processInfo.environment["DBOARD_BRANCH_UI_SNAPSHOTS"] else {
            throw XCTSkip("设置 DBOARD_BRANCH_UI_SNAPSHOTS 导出分支表检查图")
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let value = try environmentFixture()
        _ = NSApplication.shared
        let original = NSApp.appearance
        defer { NSApp.appearance = original }
        for (name, appearance, width) in [("light", NSAppearance.Name.aqua, CGFloat(650)),
                                          ("dark", .darkAqua, CGFloat(650)),
                                          ("narrow", .aqua, CGFloat(500))] {
            NSApp.appearance = NSAppearance(named: appearance)
            let vm = DBoardViewModel(loadCache: false)
            let view = DemandBranchTable(rows: DemandBranchTableData.rows(for: value))
                .environmentObject(vm).environmentObject(ThemeManager.shared).environmentObject(FontManager.shared)
                .environment(\.colorScheme, name == "dark" ? .dark : .light)
            let window = host(view, width: width, height: 330)
            window.appearance = NSAppearance(named: appearance)
            defer { window.close() }
            let content = try XCTUnwrap(window.contentView)
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: directory + "/branches-" + name + ".png"))
        }
    }

    @MainActor
    func testCurrentDemandAndDetailRenderEveryRecordedBranchWithoutChangingData() throws {
        guard let directory = ProcessInfo.processInfo.environment["DBOARD_BRANCH_UI_SNAPSHOTS"] else {
            throw XCTSkip("本机 D026 分支表核对")
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let cache = URL(fileURLWithPath: CacheFile.path)
        let before = try Data(contentsOf: cache)
        let value = try DItemStore.currentItem(id: "D026", at: cache)
        let rows = DemandBranchTableData.rows(for: value)
        XCTAssertEqual(rows.count, 4)
        XCTAssertTrue(rows.allSatisfy { $0.development != nil && $0.environment != nil })
        XCTAssertEqual(rows.first { $0.project == "canary" }?.environment, "pre-new")
        let vm = DBoardViewModel(loadCache: false)
        vm.items = [value]
        let window = host(ItemCardView(item: value, isolatedExpansion: true)
            .environmentObject(vm).environmentObject(ThemeManager.shared).environmentObject(FontManager.shared),
                          width: 650, height: 1100)
        defer { window.close() }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let root = try XCTUnwrap(window.contentView)
        let deadline = Date().addingTimeInterval(7)
        while descendants(root).compactMap({ $0 as? DemandBranchCopyView }).count < 8 && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(descendants(root).compactMap { $0 as? DemandBranchCopyView }.count, 8)
        XCTAssertEqual(try Data(contentsOf: cache), before)
        let content = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory + "/d026-detail.png"))
    }

    @MainActor
    func testIntegrationTargetCopy() throws {
        guard let directory = ProcessInfo.processInfo.environment["DBOARD_BRANCH_UI_SNAPSHOTS"] else {
            throw XCTSkip("本机 D027 推送记录核对")
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let value = try DItemStore.currentItem(id: "D027", at: URL(fileURLWithPath: CacheFile.path))
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let table = DemandBranchTable(rows: DemandBranchTableData.rows(for: value), pasteboard: clipboard,
                                      feedback: { _, _ in })
            .environmentObject(DBoardViewModel(loadCache: false))
            .environmentObject(ThemeManager.shared).environmentObject(FontManager.shared)
        let window = host(table, width: 485, height: 350)
        defer { window.close() }
        let integrations = value.environmentRepositories.filter { $0.role == "integration" }
        XCTAssertFalse(integrations.isEmpty)
        for repository in integrations {
            let project = try XCTUnwrap(repository.name)
            let name = try XCTUnwrap(repository.targetBranch)
            let cell = try target("demand-branch-environment-" + project.lowercased(), window)
            clipboard.clearContents()
            doubleClick(window, at: center(cell, in: window))
            XCTAssertEqual(clipboard.string(forType: .string), name, project)
        }
        let content = try XCTUnwrap(window.contentView)
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory + "/d027.png"))
    }

    @MainActor
    private func host<V: View>(_ view: V, width: CGFloat, height: CGFloat) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: width, height: height),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.padding(16)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor)))
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    @MainActor
    private func target(_ identifier: String, _ window: NSWindow) throws -> NSView {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let root = try XCTUnwrap(window.contentView)
        let deadline = Date().addingTimeInterval(7)
        repeat {
            if let cell = descendants(root).first(where: { ($0 as? DemandBranchCopyView)?.branchIdentifier == identifier }) {
                return cell
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        } while Date() < deadline
        return try XCTUnwrap(nil as NSView?, identifier)
    }

    @MainActor
    private func center(_ element: NSView, in window: NSWindow) -> NSPoint {
        element.convert(NSPoint(x: element.bounds.midX, y: element.bounds.midY), to: nil)
    }

    @MainActor
    private func click(_ window: NSWindow, at point: NSPoint, count: Int = 1) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: count, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))
    }

    @MainActor
    private func doubleClick(_ window: NSWindow, at point: NSPoint) {
        click(window, at: point)
        click(window, at: point, count: 2)
    }
}
