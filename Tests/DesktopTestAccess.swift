import Foundation
import XCTest

enum DesktopTestAccess {
    static func requireOptIn() throws {
        guard ProcessInfo.processInfo.environment["DBOARD_ALLOW_DESKTOP_TESTS"] == "1" else {
            throw XCTSkip("此用例会使用前台窗口或系统剪贴板；仅在桌面空闲并明确允许时设置 DBOARD_ALLOW_DESKTOP_TESTS=1")
        }
    }
}
