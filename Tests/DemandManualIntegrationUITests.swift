import AppKit
import SwiftUI
import XCTest
@testable import DBoard

final class DemandManualIntegrationUITests: XCTestCase {
    @MainActor
    func testExpandedDevelopmentCompleteCardExposesManualIntegrationAtTheTop() throws {
        _ = NSApplication.shared
        var item = DItem(id: "D024", project: "", title: "新车线索新增手机号验证", headerTitle: "新车线索新增手机号验证",
            status: .inProgress, priority: .p1, deadline: nil, branch: nil, startDate: nil, milestones: [])
        item.executionScope = String(repeating: "a", count: 64)
        item.execution = DemandExecution(stage: .developmentComplete, scopeHash: item.executionScope,
            debugPage: nil, debugURL: nil, updatedAt: "2026-12-09",
            code: [DemandCodeSnapshot(path: "/fixture", branch: "feature/fixture",
                commit: String(repeating: "a", count: 40), dirtyHash: String(repeating: "b", count: 64))])
        item.executionCodeReview = DemandCodeReview(id: item.id, needsReview: false, reason: nil)
        XCTAssertEqual(item.demandPhase, .developmentComplete)
        var completedIDs: [String] = []
        let vm = DBoardViewModel(loadCache: false, completionRequest: { completedIDs.append($0.id) })
        vm.items = [item]
        let view = NSHostingView(rootView: ItemCardView(item: item, isolatedExpansion: true, workspaceKeyboard: true)
            .environmentObject(vm).environmentObject(ThemeManager.shared).environmentObject(FontManager.shared)
            .environment(\.colorScheme, .light).background(Color.white))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 820, height: 900),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        view.layoutSubtreeIfNeeded()
        func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
        let controls = descendants(view).compactMap { $0 as? DemandKeyboardActionView }
        let start = try XCTUnwrap(controls.first { $0.keyboardIdentifier == "integration-confirm-started-D024" })
        XCTAssertEqual(controls.filter { $0.keyboardIdentifier == "integration-confirm-started-D024" }.count, 1)
        XCTAssertNil(controls.first { $0.keyboardIdentifier == "integration-pass-D024" })
        let complete = try XCTUnwrap(controls.first { $0.keyboardIdentifier == "workspace-detail-accept-D024" })
        XCTAssertTrue(complete.enabled)
        complete.activate()
        XCTAssertEqual(completedIDs, ["D024"])
        XCTAssertEqual(vm.items.first?.status, .inProgress, "Only user confirmation through the completion flow may archive")
        XCTAssertLessThan(start.convert(start.bounds, to: view).minY, 180)
        if let output = ProcessInfo.processInfo.environment["DBOARD_MANUAL_INTEGRATION_SNAPSHOT"] {
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: output))
        }
    }
}
