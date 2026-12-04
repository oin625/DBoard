import XCTest
@testable import DBoard

final class SkillUsageTests: XCTestCase {
    func testCacheLoadsSummaryWithoutDependingOnCursorFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = SkillUsageAgentData(agent: "Pi", available: true, complete: true, checkedAt: 1,
            mode: "reads", counts: ["dws": SkillUsageCount(reads: 4)], skills: [], error: nil)
        let snapshot = SkillUsageSnapshot(agents: ["Pi": source])
        try JSONEncoder().encode(snapshot).write(to: directory.appendingPathComponent("summary.json"))
        try Data("intentionally invalid cursor".utf8).write(to: directory.appendingPathComponent("pi.json"))
        let store = SkillUsageStore(directory: directory)
        XCTAssertEqual(store.snapshot.agent("Pi").counts["dws"]?.reads, 4)
    }

    func testUnavailableAndPartialSourcesDoNotBecomeFalseZero() {
        let item = SkillItem(dir: "dws", path: "/tmp/dws", name: "dws")
        var source = SkillUsageAgentData.empty("Qwen")
        XCTAssertNil(source.count(for: item))
        source.available = true; source.complete = false
        XCTAssertNil(source.count(for: item))
        source.complete = true
        XCTAssertEqual(source.count(for: item)?.calls, 0)
        source.mode = "cumulative"
        XCTAssertNil(source.count(for: item))
    }

    func testCachedCountSurvivesOfflineStateAndReadIsSeparateFromCall() {
        let item = SkillItem(dir: "dws", path: "/tmp/dws", name: "dws")
        var source = SkillUsageAgentData.empty("CloudCLI")
        source.counts["dws"] = SkillUsageCount(calls: 0, reads: 7)
        source.error = "offline"
        XCTAssertEqual(source.count(for: item)?.reads, 7)
        XCTAssertEqual(source.count(for: item)?.calls, 0)
    }

    func testPiIncludesSharedLibraryWithoutPretendingItHasIndependentFiles() {
        let vm = SkillsViewModel(libraryURL: nil, categoryURL: nil)
        var item = SkillItem(dir: "dws", path: "/tmp/dws", name: "dws")
        item.publicMember = true; item.sources = ["公共库"]
        vm.items = [item]
        XCTAssertTrue(vm.independentItems(for: "Pi").isEmpty)
        XCTAssertEqual(vm.libraryItems(for: "Pi").map(\.id), [item.id])
        vm.selectLibrary("Pi")
        XCTAssertEqual(vm.filtered.map(\.id), [item.id])
    }

    func testRemoteSameNameRemainsIndependentOfPublicDefinition() {
        let vm = SkillsViewModel(libraryURL: nil, categoryURL: nil)
        var item = SkillItem(dir: "d-board", path: "/tmp/d-board", name: "d-board")
        item.publicMember = true; item.sources = ["公共库"]
        vm.items = [item]
        let descriptor = SkillUsageRemoteSkill(name: "d-board", description: "cloud variant",
            path: "/home/admin/.claude/skills/d-board/SKILL.md", category: "云端技能", content: nil)
        var source = SkillUsageAgentData.empty("OpenCodeCLI")
        source.skills = [descriptor]
        vm.applyUsageSnapshot(SkillUsageSnapshot(agents: ["OpenCodeCLI": source]))
        XCTAssertEqual(vm.publicItems.count, 1)
        let remote = vm.independentItems(for: "OpenCodeCLI")
        XCTAssertEqual(remote.count, 1)
        XCTAssertNotEqual(remote[0].id, item.id)
        XCTAssertEqual(remote[0].remoteMachine, "opencodecli")
    }

    func testProcessRunnerAcceptsLargeInputWithoutBlockingPipes() async {
        let input = Data(repeating: 97, count: 180_000)
        let result = await Task.detached {
            ProcessRunner.run("/usr/bin/python3", arguments: ["-c", "import sys;print(len(sys.stdin.buffer.read()))"],
                              timeout: 5, standardInput: input)
        }.value
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(String(data: result.stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), "180000")
    }

    func testBuiltinInvocationDoesNotInventAFilePath() {
        var item = SkillItem(dir: "customize-opencode", path: "<built-in>", name: "customize-opencode")
        item.remoteMachine = "opencodecli"
        XCTAssertFalse(item.invocation().contains("<built-in>/SKILL.md"))
        XCTAssertTrue(item.invocation().contains("customize-opencode"))
    }
}
