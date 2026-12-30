import AppKit
import SwiftUI
import XCTest
@testable import DBoard

final class DesktopWorkspaceTests: XCTestCase {
    func testWaitingQueueTakesPrecedenceOverRecentVisits() {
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

        let waiting = WorkspaceDemandQueue.waiting(in: items)
        XCTAssertEqual(waiting.map(\.id), ["D102", "D101"])
        XCTAssertEqual(WorkspaceDemandAction.current(for: integrating)?.title, "继续联调")
        XCTAssertEqual(WorkspaceDemandAction.current(for: changed)?.title, "核对追加变更")
        let visits = ["D101", "D999", "D104", "D102", "D103"]
        XCTAssertEqual(WorkspaceDemandQueue.recent(in: items, ids: visits, excluding: Set(waiting.map(\.id))).map(\.id),
                       ["D103"])

        integrating.workflow = nil
        let updated = [integrating, changed, developing, completed]
        let updatedWaiting = WorkspaceDemandQueue.waiting(in: updated)
        XCTAssertEqual(WorkspaceDemandQueue.recent(in: updated, ids: visits, excluding: Set(updatedWaiting.map(\.id))).map(\.id),
                       ["D101", "D103"])
    }

    @MainActor
    func testWideListSelectionShowsMatchingDetailAndNarrowListStillExpandsInline() throws {
        UserDefaults.standard.register(defaults: ["reply.enabled": false])
        _ = NSApplication.shared
        let vm = DBoardViewModel(loadCache: false)
        vm.items = [item("D101"), item("D102")] + (103...140).map { item("D\($0)") }
        vm.workspacePage = .demands
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 1280, height: 740),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: DBoardRootView()
            .environment(\.demandFloatingCanvas, true)
            .buttonStyle(DemandKeyboardPrimitiveButtonStyle(base: DefaultButtonStyle()))
            .environmentObject(vm).environmentObject(ThemeManager.shared).environmentObject(FontManager.shared))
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
        XCTAssertNil(control("workspace-detail-action-D101"))
        XCTAssertNotNil(control("workspace-detail-edit-D101"))
        XCTAssertNil(control("demand-list-toggle-D101"))
        XCTAssertNil(vm.demandEditor)
        XCTAssertTrue(vm.expandedIDs.isEmpty)

        try XCTUnwrap(control("workspace-demand-open-D102")).activate()
        settle()
        XCTAssertEqual(vm.selectedID, "D102")
        XCTAssertNil(control("workspace-detail-action-D101"))
        XCTAssertNil(control("workspace-detail-action-D102"))
        XCTAssertNotNil(control("workspace-detail-edit-D102"))
        XCTAssertNil(control("demand-list-toggle-D102"))

        vm.items[0].workflow = DemandWorkflow(scopeHash: String(repeating: "0", count: 64))
        vm.items[1].workflow = DemandWorkflow(scopeHash: vm.items[1].executionScope,
                                              manualIntegrationScope: vm.items[1].executionScope)
        vm.workspacePage = .overview
        settle()
        try XCTUnwrap(control("workspace-waiting-D101")).activate()
        settle()
        XCTAssertEqual(vm.selectedID, "D101")
        XCTAssertEqual(vm.workspaceDemandSection, .workflow)
        let workflowControl = try XCTUnwrap(control("integration-confirm-started-D101"))
        let detailScroll = try XCTUnwrap(workflowControl.enclosingScrollView)
        let detailDocument = try XCTUnwrap(detailScroll.documentView)
        let visible = detailScroll.documentVisibleRect
        let top = detailDocument.isFlipped ? visible.minY : visible.maxY
        let documentTop = detailDocument.isFlipped ? detailDocument.bounds.minY : detailDocument.bounds.maxY
        XCTAssertEqual(top, documentTop, accuracy: 1, "A queue selection starts with its actions at the top")
        XCTAssertTrue(visible.contains(workflowControl.convert(workflowControl.bounds, to: detailDocument)))
        try XCTUnwrap(control("workspace-waiting-D102")).activate()
        settle()
        XCTAssertEqual(vm.selectedID, "D102")
        XCTAssertNotNil(control("integration-pass-D102"))
        XCTAssertNil(control("integration-confirm-started-D101"))

        func press(_ code: UInt16, at timestamp: TimeInterval = 0, repeating: Bool = false) throws {
            let modifiers: NSEvent.ModifierFlags = [125, 126].contains(code) ? [.numericPad, .function] : []
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: timestamp, windowNumber: window.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: repeating, keyCode: code))
            XCTAssertNil(DBoardRootView.handleKey(event, vm: vm, wideWorkspace: true))
            settle()
        }
        func assertFocus(_ id: String, line: UInt = #line) {
            XCTAssertEqual((window.firstResponder as? DemandKeyboardActionView)?.keyboardIdentifier, id, line: line)
        }
        try press(126, at: 1)
        assertFocus("workspace-waiting-D101")
        XCTAssertEqual(vm.workspaceFadingDemandID, "D101")
        try press(125, at: 1.05)
        XCTAssertEqual(vm.selectedID, "D102")
        XCTAssertNil(vm.workspaceFadingDemandID)
        try press(126, at: 1.4, repeating: true)
        assertFocus("workspace-waiting-D101")
        XCTAssertNil(vm.workspaceFadingDemandID)
        let header = try XCTUnwrap(control("workspace-detail-action-D101"))
        let headerFrame = header.convert(header.bounds, to: view)
        try press(48)
        assertFocus("workspace-detail-action-D101")
        try press(48)
        assertFocus("integration-confirm-started-D101")
        XCTAssertEqual(header.convert(header.bounds, to: view), headerFrame, "The title bar must stay in place")
        let row = try XCTUnwrap(control("workspace-waiting-D101"))
        let list = try XCTUnwrap(row.enclosingScrollView)
        let document = try XCTUnwrap(list.documentView)
        let visibleOrigin = list.documentVisibleRect.origin
        try press(53)
        assertFocus("workspace-waiting-D101")
        XCTAssertEqual(vm.selectedID, "D101")
        XCTAssertEqual(list.documentVisibleRect.origin, visibleOrigin, "Returning to a visible row must preserve its viewport")

        try press(48)
        let leadingY = document.isFlipped ? document.bounds.minY : document.bounds.maxY - list.documentVisibleRect.height
        list.contentView.scroll(to: NSPoint(x: 0, y: leadingY))
        list.reflectScrolledClipView(list.contentView)
        XCTAssertFalse(list.documentVisibleRect.contains(row.convert(row.bounds, to: document)))
        try press(53)
        assertFocus("workspace-waiting-D101")
        XCTAssertTrue(list.documentVisibleRect.contains(row.convert(row.bounds, to: document)))
        vm.items[0].workflow = nil
        settle()
        try press(125)
        assertFocus("workspace-waiting-D102")
        XCTAssertEqual(vm.selectedID, "D102")

        if let output = ProcessInfo.processInfo.environment["DBOARD_DESKTOP_SNAPSHOT"] {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: output))
        }

        vm.workspacePage = .todos
        vm.paletteQuery = "D139"
        vm.paletteRun()
        settle()
        XCTAssertEqual(vm.selectedID, "D139")
        XCTAssertNil(control("workspace-detail-action-D139"))
        XCTAssertNotNil(control("workspace-detail-edit-D139"))
        let offset = try XCTUnwrap(vm.workspaceOffsets[.demands])
        XCTAssertGreaterThan(offset, 500)

        vm.demandQuery = "D13"
        settle()
        vm.focusItem("D139")
        settle()
        let filteredOffset = try XCTUnwrap(vm.workspaceOffsets[.demands])
        vm.workspacePage = .overview
        vm.selectWorkspaceDemand("D101")
        settle()
        vm.workspacePage = .demands
        settle()
        XCTAssertEqual(vm.demandQuery, "D13")
        XCTAssertEqual(vm.selectedID, "D139")
        XCTAssertEqual(vm.workspaceOffsets[.demands] ?? -1, filteredOffset, accuracy: 2)

        window.setContentSize(NSSize(width: 900, height: 740))
        settle()
        XCTAssertNil(control("workspace-demand-open-D139"))
        XCTAssertTrue(vm.expandedIDs.contains("D139"))
        try XCTUnwrap(control("demand-list-toggle-D139")).activate()
        XCTAssertFalse(vm.expandedIDs.contains("D139"))
    }

    @MainActor
    func testWorkspaceIntegrationControlCanReceiveFocusWithoutFloatingCanvas() throws {
        _ = NSApplication.shared
        let vm = DBoardViewModel(loadCache: false)
        var demand = item("D101")
        demand.workflow = DemandWorkflow(scopeHash: String(repeating: "0", count: 64))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 520, height: 180),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: DemandIntegrationControls(item: demand, workspaceKeyboard: true)
            .environmentObject(vm).environmentObject(ThemeManager.shared).environmentObject(FontManager.shared))
        window.orderBack(nil)
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(DemandWindowKeyboardNavigation.focusControl(identifier: "integration-confirm-started-D101",
                                                                  in: window, workspaceOnly: true))
    }

    @MainActor
    func testNativeSidebarTogglePreservesWorkspace() throws {
        UserDefaults.standard.register(defaults: ["reply.enabled": false])
        _ = NSApplication.shared
        let vm = DBoardViewModel(loadCache: false, archiveStore: DemandArchiveStore(allowsRemote: false))
        vm.items = (101...140).map { item("D\($0)") }
        vm.workspacePage = .demands
        vm.selectWorkspaceDemand("D101")
        let host = NSHostingController(rootView: DBoardRootView()
            .environment(\.demandFloatingCanvas, true)
            .buttonStyle(DemandKeyboardPrimitiveButtonStyle(base: DefaultButtonStyle()))
            .environmentObject(vm).environmentObject(ThemeManager.shared).environmentObject(FontManager.shared))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 1260, height: 740),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.orderBack(nil)
        defer { window.close() }
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            host.view.layoutSubtreeIfNeeded()
        }
        settle()
        func nativeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(nativeViews) }
        func control(_ id: String) -> DemandKeyboardActionView? {
            nativeViews(host.view).compactMap { $0 as? DemandKeyboardActionView }.first { $0.keyboardIdentifier == id }
        }
        let toggle = try XCTUnwrap(window.toolbar?.items.first { $0.itemIdentifier.rawValue.contains("toggleSidebar") })
        for (width, wide) in [(1260.0, true), (1146.0, true), (1100.0, true), (1040.0, false), (900.0, false)] {
            window.setContentSize(NSSize(width: width, height: 740))
            settle()
            let rowID = wide ? "workspace-demand-open-D101" : "demand-list-toggle-D101"
            let row = try XCTUnwrap(control(rowID))
            let detail = wide ? try XCTUnwrap(control("workspace-detail-edit-D101")) : nil
            XCTAssertEqual(vm.expandedIDs.contains("D101"), !wide)
            for _ in 0..<4 {
                let before = row.convert(row.bounds, to: host.view)
                let probe = SidebarRunLoopProbe()
                let timer = Timer(timeInterval: 0.005, repeats: true) { _ in
                    MainActor.assumeIsolated { probe.tick() }
                }
                RunLoop.main.add(timer, forMode: .common)
                let button = try XCTUnwrap(toggle.view.flatMap { nativeViews($0).compactMap { $0 as? DemandKeyboardActionView }.first })
                button.activate()
                settle()
                timer.invalidate()
                print("SIDEBAR_TOGGLE", width, "longestPause", Int(probe.longestPause * 1000))
                XCTAssertTrue(control(rowID) === row)
                if let detail { XCTAssertTrue(control("workspace-detail-edit-D101") === detail) }
                XCTAssertEqual(vm.expandedIDs.contains("D101"), !wide)
                XCTAssertNotEqual(row.convert(row.bounds, to: host.view), before)
                XCTAssertEqual(vm.selectedID, "D101")
                XCTAssertEqual(vm.workspacePage, .demands)
            }
            if let directory = ProcessInfo.processInfo.environment["DBOARD_SIDEBAR_SNAPSHOTS"] {
                vm.demandSearchRequest = UUID()
                settle()
                let view = host.view
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let output = URL(fileURLWithPath: directory).appendingPathComponent("sidebar-\(Int(width)).png")
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: output)
                vm.demandSearchRequest = nil
            }
        }
    }

    @MainActor
    private final class SidebarRunLoopProbe {
        private var lastTick = Date()
        private(set) var longestPause: TimeInterval = 0
        func tick() {
            let now = Date()
            longestPause = max(longestPause, now.timeIntervalSince(lastTick))
            lastTick = now
        }
    }

    private func item(_ id: String, priority: ItemPriority = .p1) -> DItem {
        DItem(id: id, project: "工作台", title: "验证桌面需求工作区", headerTitle: "需求 \(id)",
              status: .inProgress, priority: priority, deadline: nil, branch: nil, startDate: nil, milestones: [])
    }
}
