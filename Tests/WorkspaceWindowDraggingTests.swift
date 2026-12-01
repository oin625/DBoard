import XCTest
import SwiftUI
import AppKit
@testable import DBoard

final class WorkspaceWindowDraggingTests: XCTestCase {
    @MainActor private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
    }
    @MainActor private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    @MainActor private func drag(_ window: NSWindow, header: Bool) throws {
        let root = try XCTUnwrap(window.contentView)
        root.layoutSubtreeIfNeeded()
        let target = try XCTUnwrap(descendants(root).first { view in
            let eligible = header ? (view as? DemandWindowDragView)?.isHeaderHandle == true :
                (view as? WorkspaceCardPointerView)?.activate != nil
            guard eligible, view.bounds.width > 0, view.bounds.height > 0 else { return false }
            let local = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            let point = root.superview?.convert(local, from: nil) ?? local
            return root.hitTest(point) === view
        }, "The visible header/card must have a native drag target")
        let local = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
        if let area = target as? DemandWindowDragView {
            let nativeAction = area.beginWindowDrag
            defer { area.beginWindowDrag = nativeAction }
            var receivedWindow: NSWindow?
            var receivedEvent: NSEvent?
            area.beginWindowDrag = { receivedWindow = $0; receivedEvent = $1 }
            let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: local,
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            NSApp.sendEvent(down)
            XCTAssertTrue(receivedWindow === window, "The visible header must start AppKit window dragging")
            XCTAssertTrue(receivedEvent === down)
            XCTAssertTrue(area.acceptsFirstMouse(for: down))
        } else { try drag(window, at: local) }
    }

    @MainActor private func drag(_ window: NSWindow, at point: NSPoint) throws {
        let pointer = window.convertPoint(toScreen: point)
        let origin = window.frame.origin
        let moved = NSPoint(x: pointer.x + 90, y: pointer.y - 45)
        for (type, screen) in [(NSEvent.EventType.leftMouseDown, pointer),
                               (.leftMouseDragged, moved), (.leftMouseUp, moved)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type,
                location: window.convertPoint(fromScreen: screen), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            NSApp.postEvent(event, atStart: true)
            let next = try XCTUnwrap(NSApp.nextEvent(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp],
                until: Date().addingTimeInterval(1), inMode: .default, dequeue: true))
            NSApp.sendEvent(next)
        }
        XCTAssertEqual(window.frame.minX, origin.x + 90, accuracy: 1)
        XCTAssertEqual(window.frame.minY, origin.y - 45, accuracy: 1)
        settle()
        XCTAssertEqual(window.frame.minX, origin.x + 90, accuracy: 1, "Layout must not undo a drag")
    }

    @MainActor private func fixture(_ action: (URL, DBoardViewModel) throws -> Void) throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = DemandArchiveStore(cache: root.appendingPathComponent("archive.md"),
            journalURL: root.appendingPathComponent("journal.json"), allowsRemote: false)
        let vm = DBoardViewModel(loadCache: false,
            newItemDraftStore: NewDemandDraftStore(url: root.appendingPathComponent("draft.json")),
            promptDraftStore: DemandPromptDraftStore(url: nil),
            changeDraftStore: DemandChangeDraftStore(url: nil), archiveStore: archive)
        try action(root, vm)
    }

    @MainActor func testQuickPanelsKeepHitBackingInsideTheirVisibleCard() throws {
        try fixture { root, vm in
            let quick = DemandQuickOpenWindowController(activates: false)
            quick.show(vm)
            defer { quick.close() }
            settle()
            let window = try XCTUnwrap(quick.window)
            let view = try XCTUnwrap(window.contentView)
            let parent = try XCTUnwrap(view.superview?.layer)
            let layer = try XCTUnwrap(parent.sublayers?.first { $0.name == WorkspaceNativeHitSurface.layerName })
            XCTAssertEqual(layer.frame.minX, view.frame.minX + 20, accuracy: 0.1)
            XCTAssertEqual(layer.frame.minY, view.frame.minY + 20, accuracy: 0.1)
            XCTAssertEqual(layer.frame.width, view.frame.width - 40, accuracy: 0.1)
            XCTAssertEqual(layer.frame.height, view.frame.height - 40, accuracy: 0.1)
            XCTAssertEqual(layer.cornerRadius, 23)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(layer.backgroundColor).alpha, 0.1)
            WorkspaceNativeHitSurface.install(in: view, cornerRadius: 23, inset: 20)
            XCTAssertEqual(parent.sublayers?.filter { $0.name == WorkspaceNativeHitSurface.layerName }.count, 1)
            quick.model.scope = .all
            settle()
            XCTAssertTrue(window.contentView === view)
            XCTAssertTrue(layer.superlayer === parent)

            let personal = TryQuickOpenWindowController(
                store: TryStore(url: root.appendingPathComponent("try.json"), watching: false), activates: false)
            personal.show()
            defer { personal.close() }
            settle()
            let personalView = try XCTUnwrap(personal.window?.contentView)
            let personalLayer = try XCTUnwrap(personalView.layer)
            XCTAssertEqual(personalView.bounds.width, 412, accuracy: 0.1)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(personalLayer.backgroundColor).alpha, 0.1,
                "The Try card has no outer padding; its native backing must cover the top drag area too")
            XCTAssertEqual(personalLayer.cornerRadius, 23)
            XCTAssertTrue(personalLayer.masksToBounds)

            let defaultsName = "HitBackingWeb-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
            defer { defaults.removePersistentDomain(forName: defaultsName) }
            let web = WebWorkspaceQuickOpenWindowController(preferences: WebWorkspacePreferences(defaults: defaults),
                activates: false, enter: { _ in XCTFail("Backing must not open a page") })
            web.show()
            defer { web.close() }
            settle()
            let webLayer = try XCTUnwrap(web.window?.contentView?.layer)
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(webLayer.backgroundColor).alpha, 0.1)
            XCTAssertEqual(webLayer.cornerRadius, 20)
        }
    }

    @MainActor func testCreationRetainsNativeHitSurfaceAcrossDraftUpdates() throws {
        try fixture { _, vm in
            let controller = NewDemandWindowController(activates: false)
            vm.newDemandWindowPresenter = { controller.show($0) }
            defer { controller.close() }
            vm.beginNewItemDraft()
            settle()
            let window = try XCTUnwrap(controller.window)
            let surface = try XCTUnwrap(window.contentView)
            @MainActor func assertSurface() throws {
                let layer = try XCTUnwrap(surface.layer)
                let alpha = try XCTUnwrap(layer.backgroundColor).alpha
                XCTAssertGreaterThanOrEqual(alpha, 0.1, "The native surface must receive clicks in visually empty regions")
                XCTAssertTrue(layer.masksToBounds)
                XCTAssertGreaterThan(layer.cornerRadius, 0, "The native backing must preserve the existing rounded corners")
                XCTAssertFalse(window.ignoresMouseEvents)
                XCTAssertTrue(window.isMovable)
            }
            try assertSurface()
            var draft = try XCTUnwrap(vm.newItemDraft)
            draft.name = "更新草稿后仍可点击和拖动"
            vm.updateNewItemDraft(draft)
            settle()
            XCTAssertTrue(window.contentView === surface)
            try assertSurface()
        }
    }

    @MainActor func testPlusCreationHeaderStartsNativeDragForBothKindsAndKeepsTyping() throws {
        for scope in [DemandQuickOpenScope.development, .incident] {
            try fixture { _, vm in
                let quick = DemandQuickOpenWindowController(activates: false)
                let create = NewDemandWindowController(activates: false)
                vm.newDemandWindowPresenter = { create.show($0) }
                defer { quick.close(); create.close() }
                quick.show(vm)
                quick.model.scope = scope
                let card = try XCTUnwrap(quick.window)
                let plus = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift,
                    timestamp: 0, windowNumber: card.windowNumber, context: nil, characters: "+",
                    charactersIgnoringModifiers: "+", isARepeat: false, keyCode: 24))
                XCTAssertNil(quick.handleKey(plus))
                settle()
                let window = try XCTUnwrap(create.window)
                let field = try XCTUnwrap(descendants(try XCTUnwrap(window.contentView)).compactMap { $0 as? NSTextField }
                    .first { $0.isEditable && $0.placeholderString == (scope == .incident ? "这次出现了什么问题" : "用一句话说明要做什么") })
                XCTAssertTrue(window.makeFirstResponder(field))
                let text = try XCTUnwrap(field.currentEditor() as? NSTextView)
                text.insertText("拖动后仍保留输入", replacementRange: text.selectedRange())
                window.makeFirstResponder(nil)
                settle()
                try drag(window, header: true)
                XCTAssertEqual(vm.newItemDraft?.name, "拖动后仍保留输入")
                XCTAssertEqual(vm.newItemDraft?.isIncident, scope == .incident)
                XCTAssertTrue(create.window === window)
                let before = window.frame.origin
                window.setContentSize(NSSize(width: window.frame.width + 10, height: window.frame.height + 10))
                settle()
                XCTAssertEqual(window.frame.minX, before.x, accuracy: 1)
            }
        }
    }

    @MainActor func testDemandDetailAndEditorHeadersStartDragWithoutActivatingControls() throws {
        try fixture { _, vm in
            let item = DItem(id: "D883", project: "fixture", title: "已保存内容", headerTitle: "标题拖动",
                status: .inProgress, priority: .p1, deadline: nil, branch: nil, startDate: nil, milestones: [])
            vm.items = [item]
            let detail = DemandDetailWindowController(activates: false)
            vm.demandWindowPresenter = { detail.show($0) }
            defer { detail.close() }
            vm.openDemandEditor(.inspect, item: item)
            settle()
            try drag(XCTUnwrap(detail.window), header: false)
            for kind in [DemandCardEditor.Kind.details, .prompt, .changes, .technicalPlan] {
                vm.openDemandEditor(kind, item: item)
                settle()
                let window = try XCTUnwrap(detail.window)
                try drag(window, header: true)
                XCTAssertEqual(vm.demandEditor?.kind, kind)
                XCTAssertTrue(detail.window === window)
                XCTAssertNil(window.attachedSheet)
            }
        }
    }

    @MainActor func testDeliveryAndArchivedDetailHeadersStartDragWithoutChangingTheirState() throws {
        try fixture { root, vm in
            let item = DItem(id: "D883", project: "fixture", title: "已保存内容", headerTitle: "标题拖动",
                status: .completed, priority: .p1, deadline: nil, branch: nil, startDate: nil, milestones: [])
            let plan = DemandDeliveryPlan(item: item, link: ReqFlowLink(id: 42, no: "R42"),
                projects: [DemandDeliveryProject(name: "fixture", branch: "feature/test")], key: "fixture")
            var actions = 0
            let panel = NSPanel(contentRect: NSRect(x: -10000, y: 0, width: 820, height: 780),
                styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            panel.contentView = NSHostingView(rootView: DemandDeliveryPreviewView(plan: plan,
                close: { actions += 1 }, submit: { actions += 1 })
                .demandFloatingCanvas().environmentObject(vm).environmentObject(ThemeManager.shared))
            panel.orderBack(nil)
            settle()
            try drag(panel, header: true)
            XCTAssertEqual(actions, 0)

            let cache = root.appendingPathComponent("archive.md")
            try "### D883【fixture】标题拖动 #已完成 ✅2026-11-24\n- **描述**：测试归档\n"
                .write(to: cache, atomically: true, encoding: .utf8)
            vm.demandArchives.reloadLocal()
            XCTAssertEqual(vm.demandArchives.records.count, 1)
            panel.contentView = NSHostingView(rootView: DemandArchiveSection(store: vm.demandArchives,
                filteredRecords: vm.demandArchives.records, embedded: true)
                .demandFloatingCanvas().environmentObject(vm).environmentObject(ThemeManager.shared))
            settle()
            try drag(panel, header: false)
            XCTAssertNil(vm.selectedID)
            XCTAssertTrue(vm.expandedIDs.isEmpty)
            XCTAssertEqual(vm.demandArchives.records.count, 1)
        }
    }

    @MainActor func testTryAndWebShortcutCardsMoveWithoutOpeningTheirActions() throws {
        try fixture { root, _ in
            let store = TryStore(url: root.appendingPathComponent("try.json"), watching: false)
            let model = TryQuickOpenModel()
            model.begin([
                TryEntry(id: "T001", kind: .idea, title: "想法卡片", createdAt: 1, updatedAt: 1),
                TryEntry(id: "T002", kind: .digestion, title: "学习卡片", createdAt: 1, updatedAt: 1)
            ])
            model.scope = .idea
            var opened = 0
            let panel = NSPanel(contentRect: NSRect(x: -10000, y: 0, width: 452, height: 450),
                styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: TryQuickOpenView(model: model, store: store,
                open: { _ in opened += 1 }, create: { _ in opened += 1 }).environmentObject(ThemeManager.shared))
            panel.orderBack(nil)
            defer { panel.close() }
            for scope in [TryWorkspaceModule.idea, .digestion] {
                model.scope = scope
                settle()
                try drag(panel, header: false)
                XCTAssertEqual(opened, 0)
            }

            let name = "DragWeb-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let web = WebWorkspaceQuickOpenWindowController(preferences: WebWorkspacePreferences(defaults: defaults),
                activates: false, enter: { _ in opened += 1 })
            defer { web.close() }
            web.show()
            settle()
            try drag(XCTUnwrap(web.window), header: false)
            XCTAssertEqual(opened, 0)
            XCTAssertNotNil(web.window)
        }
    }
}
