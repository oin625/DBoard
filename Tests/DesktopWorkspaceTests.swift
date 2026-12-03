import AppKit
import SwiftUI
import XCTest
@testable import DBoard

final class DesktopWorkspaceTests: XCTestCase {
    func testWaitingQueueUsesCurrentWorkflowAndRecentsExcludeCompletedOrRemovedItems() {
        var integrating = item("D101", priority: .p1)
        integrating.workflow = DemandWorkflow(scopeHash: integrating.executionScope,
                                              manualIntegrationScope: integrating.executionScope)
        var changed = item("D102", priority: .p0)
        changed.workflow = DemandWorkflow(scopeHash: String(repeating: "0", count: 64))
        let developing = item("D103")
        var completed = item("D104")
        completed.status = .completed
        completed.workflow = DemandWorkflow(scopeHash: String(repeating: "0", count: 64))
        let items = [integrating, changed, developing, completed]

        XCTAssertEqual(WorkspaceDemandQueue.waiting(in: items).map(\.id), ["D102", "D101"])
        XCTAssertEqual(WorkspaceDemandQueue.action(for: integrating), "继续联调")
        XCTAssertEqual(WorkspaceDemandQueue.action(for: changed), "核对追加变更")
        XCTAssertEqual(WorkspaceDemandQueue.recent(in: items, ids: ["D999", "D104", "D103", "D101"]).map(\.id),
                       ["D103", "D101"])
    }

    @MainActor
    func testWideListSelectionShowsMatchingDetailAndNarrowListStillExpandsInline() throws {
        UserDefaults.standard.register(defaults: ["reply.enabled": false])
        _ = NSApplication.shared
        let vm = DBoardViewModel(loadCache: false)
        vm.items = [item("D101"), item("D102")]
        vm.workspacePage = .demands
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 1280, height: 740),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: DBoardRootView().environmentObject(vm)
            .environmentObject(ThemeManager.shared).environmentObject(FontManager.shared)
            .environment(\.demandFloatingCanvas, true))
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }

        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            view.layoutSubtreeIfNeeded()
        }
        func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }
        func control(_ id: String) -> DemandKeyboardActionView? {
            nativeViews(view).compactMap { $0 as? DemandKeyboardActionView }.first { $0.keyboardIdentifier == id }
        }
        settle()
        try XCTUnwrap(control("workspace-demand-open-D101")).activate()
        settle()
        XCTAssertEqual(vm.selectedID, "D101")
        XCTAssertNotNil(control("demand-list-toggle-D101"))
        XCTAssertNil(control("demand-list-toggle-D102"))
        XCTAssertNil(vm.demandEditor)
        XCTAssertTrue(vm.expandedIDs.isEmpty)

        try XCTUnwrap(control("workspace-demand-open-D102")).activate()
        settle()
        XCTAssertEqual(vm.selectedID, "D102")
        XCTAssertNil(control("demand-list-toggle-D101"))
        XCTAssertNotNil(control("demand-list-toggle-D102"))

        if let output = ProcessInfo.processInfo.environment["DBOARD_DESKTOP_SNAPSHOT"] {
            vm.items[0].workflow = DemandWorkflow(scopeHash: String(repeating: "0", count: 64))
            vm.workspacePage = .overview
            settle()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: output))
            vm.workspacePage = .demands
        }

        window.setContentSize(NSSize(width: 900, height: 740))
        settle()
        XCTAssertNil(control("workspace-demand-open-D102"))
        try XCTUnwrap(control("demand-list-toggle-D102")).activate()
        XCTAssertEqual(vm.expandedIDs, ["D102"])
    }

    private func item(_ id: String, priority: ItemPriority = .p1) -> DItem {
        DItem(id: id, project: "工作台", title: "验证桌面需求工作区", headerTitle: "需求 \(id)",
              status: .inProgress, priority: priority, deadline: nil, branch: nil, startDate: nil, milestones: [])
    }
}
