import XCTest
import AppKit
@testable import DBoard

final class DBoardLifecycleTests: XCTestCase {
    func testExclusiveLockReleasesAndDoesNotLeakToChild() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let first = try XCTUnwrap(DBoardLifecycle.acquire(path))
        XCTAssertNotEqual(fcntl(first.fileDescriptor, F_GETFD) & FD_CLOEXEC, 0)
        XCTAssertNil(try DBoardLifecycle.acquire(path))
        try first.close()
        XCTAssertNotNil(try DBoardLifecycle.acquire(path))
    }

    @MainActor
    func testStatusMenuTargets() {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let menu = delegate.statusMenu()
        XCTAssertEqual(menu.items.map(\.title), ["重启 D板", "退出 D板"])
        XCTAssertTrue(menu.items[0].target === delegate)
        XCTAssertTrue(delegate.responds(to: menu.items[0].action))
        XCTAssertTrue(menu.items[1].target === NSApp)
        XCTAssertEqual(menu.items[1].action, #selector(NSApplication.terminate(_:)))
    }
}
