import XCTest
@testable import DBoard

final class GlobalRulesLibraryTests: XCTestCase {
    func testSaveWritesOriginalFileAndKeepsOtherRulesSeparate() throws {
        try withStore { store in
            let shared = GlobalRuleDocument.shared
            let codex = try XCTUnwrap(GlobalRuleDocument.agents.first { $0.title == "Codex" })
            let sharedOriginal = try store.load(shared)
            XCTAssertNil(sharedOriginal.data)
            let saved = try store.save("# 公共\n", for: shared, basedOn: sharedOriginal)
            _ = try store.save("# Codex\n", for: codex, basedOn: store.load(codex))
            XCTAssertEqual(try store.load(shared), saved)
            XCTAssertEqual(try String(contentsOf: store.home.appendingPathComponent(".AGENTS.md"), encoding: .utf8), "# 公共\n")
            XCTAssertEqual(try String(contentsOf: store.home.appendingPathComponent(".codex/AGENTS.md"), encoding: .utf8), "# Codex\n")
        }
    }

    func testStaleDraftDoesNotOverwriteEditsOutsideBoard() throws {
        try withStore { store in
            let document = GlobalRuleDocument.shared
            let original = try store.save("initial", for: document, basedOn: store.load(document))
            try Data("external".utf8).write(to: original.url)
            XCTAssertThrowsError(try store.save("stale draft", for: document, basedOn: original)) { error in
                XCTAssertEqual(error as? GlobalRuleStore.RuleError, .changedOnDisk)
            }
            XCTAssertEqual(try store.load(document).text, "external")
        }
    }

    func testSaveUpdatesSymlinkTargetWithoutReplacingLink() throws {
        try withStore { store in
            let document = GlobalRuleDocument.shared
            let link = store.home.appendingPathComponent(document.relativePath)
            let target = store.home.appendingPathComponent("shared.md")
            try Data("initial".utf8).write(to: target)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            _ = try store.save("edited", for: document, basedOn: store.load(document))
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), target.path)
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "edited")
        }
    }

    private func withStore(_ body: (GlobalRuleStore) throws -> Void) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try body(GlobalRuleStore(home: home))
    }
}
