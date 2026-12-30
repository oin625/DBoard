import XCTest
import SwiftUI
import AppKit
@testable import DBoard

final class SettingsAppearanceTests: XCTestCase {
    @MainActor
    func testSettingsSidebarToggleDoesNotExposeToolbarOverflow() throws {
        try DesktopTestAccess.requireOptIn()
        UserDefaults.standard.register(defaults: ["reply.enabled": false])
        _ = NSApplication.shared
        let name = "DBoardSettingsSidebar-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = WorkspacePreferences(defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 840, height: 650),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: DBoardSettingsView(theme: ThemeManager(defaults: defaults), preferences: preferences))
        host.sizingOptions = []
        window.contentViewController = host
        window.setContentSize(NSSize(width: 840, height: 650))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let frame = try XCTUnwrap(window.contentView?.superview)
        let toolbar = try XCTUnwrap(window.toolbar)
        let toggle = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier.rawValue == "settings-sidebar-toggle" })
        XCTAssertNil(toggle.view, "Use the system toolbar button appearance, matching the home window")
        XCTAssertTrue(window.titlebarAccessoryViewControllers.isEmpty, "Do not add a separate titlebar accessory button")
        let toggleView = try XCTUnwrap(descendants(frame).first {
            $0.accessibilityLabel() == "展开或收起设置侧栏" || $0.toolTip == "展开或收起设置侧栏"
        })
        let split = try XCTUnwrap(descendants(host.view).compactMap { $0 as? NSSplitView }.first)
        let output = ProcessInfo.processInfo.environment["DBOARD_SETTINGS_SNAPSHOTS"]
        if let output { try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true) }
        for width in [800.0, 1000.0] {
            window.setContentSize(NSSize(width: width, height: 650))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let originalButtonFrame = toggleView.convert(toggleView.bounds, to: nil)
            let point = NSPoint(x: originalButtonFrame.midX, y: originalButtonFrame.midY)
            let originalScreenPoint = window.convertPoint(toScreen: point)
            for iteration in 0..<4 {
                let before = split.subviews.map { $0.frame }
                let timing = SidebarTimingProbe()
                let timer = Timer(timeInterval: 0.005, repeats: true) { _ in
                    MainActor.assumeIsolated { timing.tick() }
                }
                RunLoop.main.add(timer, forMode: .common)
                let clickStarted = Date()
                // Keep clicking the same position throughout collapse/expand cycles.
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
                    NSApp.sendEvent(event)
                }
                let clickDuration = Date().timeIntervalSince(clickStarted)
                var lostToggle = false
                var sawOverflow = false
                var movedToggle = false
                var transitionLayouts = Set<String>()
                let end = Date().addingTimeInterval(0.4)
                while Date() < end {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.005))
                    transitionLayouts.insert(split.subviews.map { NSStringFromRect($0.frame) }.joined(separator: ";"))
                    lostToggle = lostToggle || toggleView.window !== window || toggleView.isHiddenOrHasHiddenAncestor
                        || !descendants(frame).contains { $0 === toggleView }
                    let buttonFrame = toggleView.convert(toggleView.bounds, to: nil)
                    let screenPoint = window.convertPoint(toScreen: NSPoint(x: buttonFrame.midX, y: buttonFrame.midY))
                    movedToggle = movedToggle || abs(screenPoint.x - originalScreenPoint.x) > 0.5
                        || abs(screenPoint.y - originalScreenPoint.y) > 0.5
                        || !buttonFrame.contains(point)
                    sawOverflow = sawOverflow || descendants(frame).contains {
                        String(describing: type(of: $0)).localizedCaseInsensitiveContains("clippeditems") && !$0.isHiddenOrHasHiddenAncestor
                    }
                }
                timer.invalidate()
                if ProcessInfo.processInfo.environment["DBOARD_SIDEBAR_TIMING"] != nil {
                    print("SETTINGS_SIDEBAR_TIMING", width, iteration.isMultiple(of: 2) ? "collapse" : "expand",
                        "clickMs", Int(clickDuration * 1000), "longestPauseMs", Int(timing.longestPause * 1000),
                        "transitionLayouts", transitionLayouts.count)
                }
                XCTAssertFalse(lostToggle, "The sidebar button must remain visible throughout the transition")
                XCTAssertFalse(movedToggle, "The sidebar button must keep the same screen position so repeated clicks need no mouse movement")
                XCTAssertFalse(sawOverflow, "Collapsing the settings sidebar must not flash the toolbar overflow button")
                XCTAssertEqual(toolbar.items.map { $0.itemIdentifier.rawValue }, ["settings-page-title", "settings-sidebar-toggle"],
                    "Keep the home window's title-then-toggle order without split-tracking spacers or a second toggle")
                XCTAssertNotEqual(split.subviews.map { $0.frame }, before, "The sidebar must actually collapse or expand")
                XCTAssertEqual(preferences.settingsPage, .general)
                XCTAssertTrue(window.contentViewController === host)
                if let output, width == 800, iteration < 2 {
                    let bitmap = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
                    frame.cacheDisplay(in: frame.bounds, to: bitmap)
                    let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try image.write(to: URL(fileURLWithPath: output + "/sidebar-\(iteration == 0 ? "collapsed" : "expanded").png"))
                }
            }
        }
    }

    @MainActor
    private final class SidebarTimingProbe {
        private var lastTick = Date()
        private(set) var longestPause: TimeInterval = 0
        func tick() {
            let now = Date()
            longestPause = max(longestPause, now.timeIntervalSince(lastTick))
            lastTick = now
        }
    }

    @MainActor
    func testSettingsPagesShareWindowSkinAndSwitchWithoutRecreatingWindow() throws {
        _ = NSApplication.shared
        let name = "DBoardSettingsSkin-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let theme = ThemeManager(defaults: defaults)
        let preferences = WorkspacePreferences(defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: 0, width: 840, height: 650),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingController(rootView: DBoardSettingsView(theme: theme, preferences: preferences))
        hosting.sizingOptions = []
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 840, height: 650))
        window.orderBack(nil)
        defer { window.close() }
        let output = ProcessInfo.processInfo.environment["DBOARD_SETTINGS_SNAPSHOTS"]
        if let output { try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true) }
        var lastImage: Data?
        for (palette, appearance) in [(DBoardTheme.glass, NSAppearance.Name.aqua), (.sand, .darkAqua)] {
            theme.current = palette
            window.appearance = NSAppearance(named: appearance)
            for page in SettingsPage.allCases {
                preferences.settingsPage = page
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
                XCTAssertTrue(window.titlebarAppearsTransparent)
                XCTAssertEqual(window.titlebarSeparatorStyle, .none)
                XCTAssertEqual(window.isOpaque, !palette.nativeBlur)
                XCTAssertTrue(window.contentViewController === hosting)
                let title = try XCTUnwrap(window.toolbar?.items.first {
                    $0.itemIdentifier.rawValue == "settings-page-title"
                }?.view as? NSTextField)
                XCTAssertEqual(title.stringValue, page.title)
                let view = try XCTUnwrap(window.contentView)
                view.layoutSubtreeIfNeeded()
                XCTAssertGreaterThanOrEqual(view.bounds.width, 800)
                XCTAssertGreaterThanOrEqual(view.bounds.height, 620)
                let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                if page == .appearance {
                    if let lastImage { XCTAssertNotEqual(image, lastImage) }
                    lastImage = image
                }
                if let output {
                    try image.write(to: URL(fileURLWithPath: output + "/" + palette.id + "-" + page.rawValue + ".png"))
                }
            }
        }
    }
}
