import AppKit
import SwiftUI
import XCTest
@testable import DBoard

final class PageSearchTests: XCTestCase {
    @MainActor
    func testSearchRoutesOnlyToTheEventWindowAndDismissesBeforeWorkspace() throws {
        _ = NSApplication.shared
        let window = makeWindow()
        let other = makeWindow()
        defer { window.close(); other.close() }
        let vm = DBoardViewModel(loadCache: false)
        vm.workspacePage = .drawings
        let target = PageSearchKeyView()
        let inactive = PageSearchKeyView()
        window.contentView?.addSubview(inactive)
        window.contentView?.addSubview(target)
        inactive.open = { XCTFail("Inactive page received Find") }
        target.enabled = true
        var opens = 0, closes = 0, dismissals = 0
        target.open = {
            opens += 1
            target.close = { closes += 1; target.close = nil }
        }
        defer { target.open = nil; target.close = nil }

        let find = try key("f", code: 3, modifiers: .command, in: window)
        let escape = try key("\u{1b}", code: 53, in: window)
        let otherFind = try key("f", code: 3, modifiers: .command, in: other)
        XCTAssertFalse(PageSearchKeyView.route(otherFind))
        XCTAssertFalse(PageSearchKeyView.route(try key("f", code: 3, modifiers: [.command, .shift], in: window)))
        vm.paletteOpen = true
        XCTAssertNotNil(DBoardRootView.handleKey(find, vm: vm))
        XCTAssertEqual(opens, 0)
        vm.paletteOpen = false
        XCTAssertNil(DBoardRootView.handleKey(find, vm: vm))
        XCTAssertEqual(opens, 1)
        XCTAssertNotNil(vm.workspaceSearchReveal)
        XCTAssertNil(DBoardRootView.handleKey(escape, vm: vm, dismiss: { dismissals += 1 }))
        XCTAssertEqual(closes, 1)
        XCTAssertEqual(dismissals, 0)
        XCTAssertNil(DBoardRootView.handleKey(escape, vm: vm, dismiss: { dismissals += 1 }))
        XCTAssertEqual(dismissals, 1)
    }

    @MainActor
    func testHostedSearchStartsHiddenAndReopensWithoutThePriorQuery() throws {
        _ = NSApplication.shared
        let window = makeWindow()
        let state = SearchState()
        window.contentView = NSHostingView(rootView: SearchFixture(state: state))
        window.orderBack(nil)
        defer { window.close() }
        func settle() {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        settle()
        XCTAssertFalse(state.fieldAppeared)
        let find = try key("f", code: 3, modifiers: .command, in: window)
        let escape = try key("\u{1b}", code: 53, in: window)
        XCTAssertTrue(PageSearchKeyView.route(find))
        settle()
        XCTAssertTrue(state.fieldAppeared)
        state.query = "fixture"
        settle()
        XCTAssertTrue(PageSearchKeyView.route(escape))
        settle()
        XCTAssertFalse(state.fieldAppeared)
        XCTAssertEqual(state.query, "")
        XCTAssertTrue(PageSearchKeyView.route(find))
        settle()
        XCTAssertTrue(state.fieldAppeared)
    }

    @MainActor
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 360, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @MainActor
    private func key(_ text: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                    characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
    }

    private final class SearchState: ObservableObject {
        @Published var query = ""
        var fieldAppeared = false
    }

    private struct SearchFixture: View {
        @ObservedObject var state: SearchState
        @State private var request: UUID?
        @FocusState private var focused: Bool

        var body: some View {
            VStack {
                Text("Search fixture")
                if request != nil {
                    TextField("Find", text: $state.query)
                        .pageSearchFocus($focused, request: request)
                        .onAppear { state.fieldAppeared = true }
                        .onDisappear { state.fieldAppeared = false }
                }
            }
            .pageSearchKeys(routedByWindow: true, isOpen: request != nil, open: { request = UUID() }) {
                focused = false
                state.query = ""
                request = nil
            }
        }
    }
}
