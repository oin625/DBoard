import XCTest
import SwiftUI
import AppKit
@testable import DBoard

final class SkillLibraryTests: XCTestCase {
    private func model() -> SkillsViewModel {
        let vm = SkillsViewModel(libraryURL: nil, categoryURL: nil)
        vm.libraryScope = "全部技能"
        return vm
    }
    private func skill(_ name: String, source: String = "Codex", enabled: Bool = true) -> SkillItem {
        SkillItem(dir: name, path: "/tmp/" + name, name: name, desc: "用于开发工作",
                  enabled: enabled, category: "开发工具", sources: [source])
    }

    func testMapSkillsStayInTheirSourceAndSelectionIsVisible() {
        let vm = model()
        var shared = skill("shared", source: "公共库")
        shared.publicMember = true; shared.category = "开发"
        var own = skill("own", source: "Qwen"); own.category = "公司工具"
        vm.items = [shared, own]
        XCTAssertEqual(vm.mapSkills(for: "CloudCLI", category: "开发").map(\.id), [shared.id])
        XCTAssertEqual(vm.mapSkills(for: "Qwen", category: "公司工具").map(\.id), [own.id])
        vm.search = "no-match"
        vm.selectMapSkill(own, scope: "Qwen")
        XCTAssertEqual(vm.mapSelectionScope, "Qwen")
        XCTAssertEqual(vm.selectionID, own.id)
        XCTAssertTrue(vm.matchedItems.contains { $0.id == own.id })
    }

    func testKeyboardSelectionSkipsCollapsedCategories() {
        let vm = model()
        var first = skill("first"); first.category = "通用开发指导"
        var second = skill("second"); second.category = "业务开发与排查"
        vm.items = [first, second]
        vm.toggleCategory("通用开发指导")
        vm.moveSelection(by: 1)
        XCTAssertEqual(vm.selectionID, second.id)
        vm.moveSelection(by: -1)
        XCTAssertEqual(vm.selectionID, second.id)
    }

    func testCollapsedCategoriesAreIndependentAndRestoreOnReturn() {
        let vm = model()
        vm.selectLibrary("公共库")
        vm.toggleCategory("开发")
        XCTAssertTrue(vm.isCategoryCollapsed("开发"))
        vm.selectLibrary("Qwen")
        XCTAssertFalse(vm.isCategoryCollapsed("开发"))
        vm.selectLibrary("公共库")
        XCTAssertTrue(vm.isCategoryCollapsed("开发"))
        vm.toggleCategory("开发")
        XCTAssertFalse(vm.isCategoryCollapsed("开发"))
    }

    func testMapCategoryCountsDoNotCountPublicSkillsAsAgentIndependent() {
        let vm = model()
        var shared = skill("shared", source: "公共库")
        shared.publicMember = true; shared.category = "开发"
        shared.sources += ["Qwen"]
        var own = skill("own", source: "Qwen"); own.category = "公司工具"
        vm.items = [shared, own]
        XCTAssertEqual(vm.categoryCounts(for: "公共库").first?.1, 1)
        XCTAssertEqual(vm.categoryCounts(for: "CloudCLI").first?.1, 1)
        XCTAssertEqual(vm.categoryCounts(for: "Qwen").first?.0, "公司工具")
    }

    func testEveryScopeGroupsItsOwnSearchResultsByCategory() {
        let vm = model()
        var a = skill("review", source: "公共库"); a.publicMember = true; a.category = "通用开发指导"
        var b = skill("query", source: "公共库"); b.publicMember = true; b.category = "业务开发与排查"
        var c = skill("qwen-company", source: "Qwen"); c.category = "公司工具"
        vm.items = [b, c, a]
        vm.selectLibrary("公共库")
        XCTAssertEqual(vm.filteredGroups.map(\.category), ["通用开发指导", "业务开发与排查"])
        XCTAssertEqual(vm.filteredGroups.flatMap(\.items).count, 2)
        vm.search = "review"
        XCTAssertEqual(vm.filteredGroups.map(\.category), ["通用开发指导"])
        vm.selectLibrary("Qwen")
        XCTAssertEqual(vm.filteredGroups.map(\.category), ["公司工具"])
        XCTAssertEqual(vm.filteredGroups[0].items[0].id, c.id)
    }

    func testPublicCategoryIgnoresLegacyOverrideAndKeepsNewAssignments() {
        let vm = model()
        var shared = skill("code-review", source: "公共库")
        shared.publicMember = true; shared.catalogCategory = "通用开发指导"
        vm.items = [shared]
        vm.overrides["code-review"] = "其他"
        vm.assign(shared, to: "自定义审查")
        XCTAssertEqual(vm.items[0].category, "自定义审查")
        XCTAssertEqual(vm.overrides["code-review"], "其他")
        vm.resetCategory(vm.items[0])
        XCTAssertEqual(vm.items[0].category, "通用开发指导")
    }

    func testReturningToScopeRestoresSearchCategoryAndSelection() {
        let vm = model()
        vm.selectLibrary("公共库")
        vm.search = "review"; vm.categoryFilter = "开发"; vm.selectionID = "code-review"
        vm.selectLibrary("Qwen")
        XCTAssertEqual(vm.search, "")
        vm.search = "luban"
        vm.selectLibrary("公共库")
        XCTAssertEqual(vm.search, "review")
        XCTAssertEqual(vm.categoryFilter, "开发")
        XCTAssertEqual(vm.selectionID, "code-review")
        vm.selectLibrary("Qwen")
        XCTAssertEqual(vm.search, "luban")
    }

    func testPublicScopeSeparatesIndependentAndRetiredEntries() {
        let vm = model()
        var shared = skill("shared", source: "公共库")
        shared.publicMember = true; shared.sources += ["Codex"]
        var retired = skill("old"); retired.governanceStatus = "已退役"
        vm.items = [shared, skill("company", source: "Qwen"), retired]
        vm.selectLibrary("公共库")
        XCTAssertEqual(vm.filtered.map(\.name), ["shared"])
        XCTAssertEqual(vm.independentItems(for: "Codex").count, 0)
        vm.selectLibrary("Qwen")
        XCTAssertEqual(vm.filtered.map(\.name), ["company"])
        vm.selectLibrary("留存与兼容")
        XCTAssertEqual(vm.filtered.map(\.name), ["old"])
    }

    func testActualPublicCatalogAndAgentScan() throws {
        guard ProcessInfo.processInfo.environment["DBOARD_REAL_SKILLS"] == "1" else { return }
        let vm = model()
        vm.items = SkillsViewModel.performScan()
        XCTAssertEqual(vm.publicItems.count, 39)
        XCTAssertEqual(vm.independentItems(for: "Qwen").count, 12) // ycws-help is already public, not independent.
        XCTAssertFalse(vm.currentItems.contains { $0.dir == "ai-java-debugger" })
        print("SKILLS_COUNTS public=\(vm.publicItems.count) agents=\(SkillsViewModel.agentOrder.map { "\($0):\(vm.independentItems(for: $0).count)" }) retained=\(vm.assetItems.count)")
    }

    func testSharedCompatibilityAndPluginsAreDiscoverableWithoutLegacyMixingIn() {
        let vm = model()
        vm.items = [skill("native"), skill("compatible", source: "Claude 兼容"),
                    skill("plugin", source: "Codex 插件"), skill("system", source: "Codex 系统"),
                    skill("legacy", source: "Claude 遗留", enabled: false)]
        XCTAssertEqual(Set(vm.currentItems.map(\.name)), ["native", "compatible", "plugin", "system"])
        XCTAssertEqual(vm.assetItems.map(\.name), ["legacy"])
        vm.sourceFilter = "共享"
        XCTAssertEqual(vm.filtered.map(\.name), ["compatible"])
        vm.switchScope(assetLibrary: true)
        XCTAssertEqual(vm.filtered.map(\.name), ["legacy"])
        XCTAssertEqual(vm.sourceFilter, "全部来源")
    }

    func testFavoritesAndPersonalDescriptionsSurviveReloadAndCanBeRemoved() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("metadata.json")
        let item = skill("review")
        let vm = SkillsViewModel(libraryURL: url, categoryURL: nil)
        vm.toggleFavorite(item)
        vm.setNote("  检查我的 Java 改动  ", for: item)
        let restored = SkillsViewModel(libraryURL: url, categoryURL: nil)
        XCTAssertTrue(restored.favorites.contains(item.id))
        XCTAssertEqual(restored.note(for: item), "检查我的 Java 改动")
        restored.toggleFavorite(item)
        restored.setNote("", for: item)
        let empty = SkillsViewModel(libraryURL: url, categoryURL: nil)
        XCTAssertTrue(empty.favorites.isEmpty)
        XCTAssertEqual(empty.note(for: item), "")
    }

    func testSearchMatchesDeclaredNameCategoryAndPersonalNoteWithoutHealthPriority() {
        let vm = model()
        var a = skill("a"); a.health = .healthy
        var z = skill("z"); z.health = .broken
        z.name = "Readable Review"
        vm.items = [z, a]
        XCTAssertEqual(vm.filtered.map(\.name), ["a", "Readable Review"])
        vm.search = "readable"
        XCTAssertEqual(vm.filtered.map(\.name), ["Readable Review"])
        vm.setNote("排查超时", for: a)
        vm.search = " 超时 "
        XCTAssertEqual(vm.filtered.map(\.name), ["a"])
        vm.search = "开发工具"
        XCTAssertEqual(vm.filtered.count, 2)
        vm.search = ""
        vm.toggleFavorite(z)
        XCTAssertEqual(vm.filtered.first?.name, "Readable Review")
        vm.favoritesOnly = true
        XCTAssertEqual(vm.filtered.map(\.name), ["Readable Review"])
    }

    func testPaginationCountsActualMatchesAndResetsWhenSwitchingScope() {
        let vm = model()
        vm.items = (0..<85).map { skill(String(format: "skill-%03d", $0)) }
        XCTAssertEqual(vm.filtered.count, 40)
        XCTAssertTrue(vm.canLoadMore)
        vm.loadMoreAssets()
        XCTAssertEqual(vm.filtered.count, 80)
        vm.loadMoreAssets()
        XCTAssertEqual(vm.filtered.count, 85)
        XCTAssertFalse(vm.canLoadMore)
        vm.search = "skill-080"
        XCTAssertEqual(vm.matchedItems.count, 1)
        XCTAssertFalse(vm.canLoadMore)
        vm.switchScope(assetLibrary: false)
        XCTAssertEqual(vm.assetLimit, 40)
    }

    func testClassificationOnlyWritesSeparateMetadataAndSupportsCompatibleSkills() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let document = directory.appendingPathComponent("SKILL.md")
        try "original".write(to: document, atomically: true, encoding: .utf8)
        var item = skill("compatible", source: "Claude 兼容")
        item.origin = "Claude 兼容"
        let categories = directory.appendingPathComponent("categories.json")
        let vm = SkillsViewModel(libraryURL: nil, categoryURL: categories)
        vm.items = [item]
        vm.addCategory("我的调试")
        vm.assign(item, to: "我的调试")
        XCTAssertEqual(vm.items[0].category, "我的调试")
        vm.renameCategory("我的调试", to: "排查")
        XCTAssertEqual(vm.items[0].category, "排查")
        let restored = SkillsViewModel(libraryURL: nil, categoryURL: categories)
        restored.loadOverrides()
        XCTAssertEqual(restored.overrides[item.dir], "排查")
        vm.deleteCategory("排查")
        XCTAssertNotEqual(vm.items[0].category, "排查")
        XCTAssertFalse(vm.loading, "Pure classification changes should not rescan the machine")
        XCTAssertEqual(try String(contentsOf: document, encoding: .utf8), "original")
    }

    func testMetadataParserDoesNotInventProblemsFromShortDescriptionOrDifferentDirectory() {
        let item = SkillsViewModel.parseDefinition("""
        ---
        name: review
        description: Code review
        ---
        状态：**未验证**
        """, directory: "some-other-folder", path: "/tmp/fixture")
        XCTAssertEqual(item.health, .healthy)
        XCTAssertTrue(item.problems.isEmpty)
        XCTAssertTrue(item.hints.isEmpty)
        XCTAssertEqual(item.name, "review")
        XCTAssertEqual(item.desc, "Code review")
    }

    func testMetadataParserReadsMultilineDescriptionAndReportsOnlyMissingMetadata() {
        let folded = SkillsViewModel.parseDefinition("""
        ---
        name: review
        description: >-
          Check code changes
          and boundary cases.
        disable-model-invocation: true
        ---
        """, directory: "review", path: "/tmp/fixture")
        XCTAssertEqual(folded.desc, "Check code changes and boundary cases.")
        XCTAssertTrue(folded.manualOnly)
        XCTAssertTrue(folded.problems.isEmpty)
        let missing = SkillsViewModel.parseDefinition("# A document", directory: "review", path: "/tmp/fixture")
        XCTAssertEqual(missing.problems, ["SKILL.md 缺少文件头元数据"])
        let crlf = SkillsViewModel.parseDefinition("---\r\nname: review\r\ndescription: 中文说明\r\n---\r\n",
                                                   directory: "review", path: "/tmp/fixture")
        XCTAssertEqual(crlf.desc, "中文说明")
    }

    func testCopyUsesSelectedSourceInsteadOfGuessingASkillName() {
        var item = skill("review")
        item.name = "Read Code"
        let result = item.invocation(at: "/tmp/another installation")
        XCTAssertTrue(result.contains("/tmp/another installation/SKILL.md"))
        XCTAssertFalse(result.contains("/tmp/review/SKILL.md"))
        XCTAssertTrue(result.hasSuffix("我的任务：\n"))
        var other = skill("review")
        other.name = "Different Skill"
        XCTAssertNotEqual(item.id, other.id)
    }

    @MainActor
    func testRenderOnlySkillsLibrary() throws {
        guard let output = ProcessInfo.processInfo.environment["DBOARD_SKILLS_SNAPSHOTS"] else {
            throw XCTSkip("Set DBOARD_SKILLS_SNAPSHOTS to render only this module")
        }
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
        let body = """
        ---
        name: code-review
        description: 检查需求对应的代码改动，找出行为和边界问题。
        ---
        # 代码审查
        先读需求，再核对真实改动。
        - 按风险列出具体问题。
        - 给出代码位置和可复现的场景。
        """
        try body.write(to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let vm = model()
        vm.items = [
            SkillItem(dir: "dboard-feedback", path: directory.path, name: "dboard-feedback",
                      desc: "承接 D板需求，读取最新现状并将进度、变更与联调结果记回面板。", category: "个人效率", sources: ["Codex", "共享"]),
            SkillItem(dir: "code-review", path: directory.path, name: "code-review",
                      desc: "检查需求对应的代码改动，找出行为和边界问题。", category: "开发方法论", sources: ["共享"]),
            SkillItem(dir: "systematic-debugging", path: directory.path, name: "systematic-debugging",
                      desc: "复现问题、寻找证据，并沿调用链定位根因。", category: "开发方法论", sources: ["共享"]),
            SkillItem(dir: "gateway-auto-register", path: directory.path, name: "gateway-auto-register",
                      desc: "配置网关接口、权限与环境映射，生成调用入口。", category: "TMYC", sources: ["共享"]),
            SkillItem(dir: "playwright-skill", path: directory.path, name: "playwright-skill",
                      desc: "浏览器交互与页面验证。支持截图和复现用户操作。", category: "浏览器", sources: ["Codex"]),
            SkillItem(dir: "dws", path: directory.path, name: "dws",
                      desc: "维护钉钉文档和知识库文件。", category: "钉钉", sources: ["共享"]),
            SkillItem(dir: "skill-creator", path: directory.path, name: "skill-creator",
                      desc: "创建和更新技能说明，组织可复用的工作流程。", category: "元技能", sources: ["系统"]),
            SkillItem(dir: "design", path: directory.path, name: "design",
                      desc: "设计清晰、自然的桌面应用布局和交互。", category: "设计/动画", sources: ["插件"])
        ]
        if ProcessInfo.processInfo.environment["DBOARD_REAL_SKILLS"] == "1" {
            vm.items = SkillsViewModel.performScan()
            vm.applyUsageSnapshot(SkillUsageStore.shared.snapshot)
            vm.selectLibrary("公共库")
        }
        vm.toggleFavorite(vm.items[0])
        vm.toggleFavorite(vm.items[1])
        let domain = "SkillLibraryPreview-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let theme = ThemeManager(defaults: defaults)
        let font = FontManager(defaults: defaults)
        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }

        for (name, width, appearance, selection) in [
            ("library-light", CGFloat(1060), NSAppearance.Name.aqua, Optional<String>.none),
            ("detail-light", CGFloat(1060), NSAppearance.Name.aqua, Optional("code-review")),
            ("detail-min", CGFloat(760), NSAppearance.Name.aqua, Optional("code-review")),
            ("library-dark", CGFloat(1060), NSAppearance.Name.darkAqua, Optional<String>.none),
            ("map-min", CGFloat(760), NSAppearance.Name.aqua, Optional<String>.none),
            ("map-expanded", CGFloat(1060), NSAppearance.Name.aqua, Optional<String>.none),
            ("map-inline", CGFloat(1060), NSAppearance.Name.aqua, Optional<String>.none)
        ] {
            NSApp.appearance = NSAppearance(named: appearance)
            vm.mapExpandedScopes = name == "map-expanded" || name == "map-inline" ? ["公共库", "Qwen"] : []
            vm.mapExpandedCategories = []
            vm.selectionID = nil
            if name == "map-inline", let review = vm.items.first(where: { $0.id == "code-review" }) {
                vm.mapExpandedCategories = ["公共库::" + review.category]
                vm.selectMapSkill(review, scope: "公共库")
            }
            let host = NSHostingController(rootView:
                SkillsBoardView(refreshOnAppear: false, initialSelection: selection)
                    .environmentObject(vm).environmentObject(theme).environmentObject(font)
                    .environment(\.dboardFontOverride, .system)
                    .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light))
            host.sizingOptions = []
            let window = DemandWorkspaceWindow(contentRect: NSRect(x: -10000, y: 0, width: width, height: 740))
            window.setContent(host)
            window.appearance = NSAppearance(named: appearance)
            window.setContentSize(NSSize(width: width, height: 740))
            window.setFrameOrigin(NSPoint(x: -10000, y: 0))
            window.orderBack(nil)
            defer { window.close() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let content = try XCTUnwrap(window.contentView)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.bounds.width, width, accuracy: 1)
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: output + "/" + name + ".png"))
        }
    }
}
