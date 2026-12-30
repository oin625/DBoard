import XCTest
import Foundation
import AppKit
@testable import DBoard

final class DemandDebuggingTests: XCTestCase {
    private func fixture(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DBoardDebug-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("cache.md")
        try """
        ## 🟡 重要
        ### D014【ultra】锁券测试 #进行中 📅2026-11-01 →🎯11.20
        - **项目**：ultra；audi
        - **描述**：锁券后查询照片
        - **分支**：待定
        - **提示词**：
            ## 要做什么
            拆出锁券
            ## 补充说明
            保留失败信息
        - **进度**：
            - 11.1: 开发完成，待联调。
        """.write(to: file, atomically: true, encoding: .utf8)
        let repository = dir.appendingPathComponent("ultra")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        XCTAssertTrue(HandoffCLIFixture.run("/usr/bin/git", arguments: ["-C", repository.path, "init", "-q", "-b", "feature/fixture"]).succeeded)
        XCTAssertTrue(HandoffCLIFixture.run("/usr/bin/git", arguments: ["-C", repository.path, "-c", "user.name=DBoard Test",
            "-c", "user.email=test@example.invalid", "commit", "--allow-empty", "-qm", "测试初始提交"]).succeeded)
        let show = try cli(file, ["show", "D014"])
        let item = try XCTUnwrap(show["item"] as? [String: Any])
        _ = try cli(file, ["report", "D014", "--expect-title", try XCTUnwrap(item["title"] as? String),
            "--expect-revision", try XCTUnwrap(item["revision"] as? String), "--repo", repository.path, "--no-sync"])
        try body(file)
    }

    private func cli(_ file: URL, _ arguments: [String]) throws -> [String: Any] {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tools/dboard_ai.py").path
        let result = HandoffCLIFixture.run("/usr/bin/env", arguments: ["python3", source, "--cache", file.path] + arguments)
        XCTAssertEqual(result.exitCode, 0, String(data: result.stdout, encoding: .utf8) ?? "")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: result.stdout) as? [String: Any])
    }
    private func report(_ file: URL, stage: String, extra: [String] = []) throws {
        let response = try cli(file, ["show", "D014"])
        let item = try XCTUnwrap(response["item"] as? [String: Any])
        _ = try cli(file, ["report", "D014", "--expect-title", try XCTUnwrap(item["title"] as? String),
                          "--expect-revision", try XCTUnwrap(item["revision"] as? String),
                          "--summary", "本轮核验结果已记录，待用户验收。", "--details", "已核对本需求接口与关键业务步骤。",
                          "--stage", stage, "--no-sync"] + (stage == "developing" ? [] : ["--expect-code", try XCTUnwrap(item["code_revision"] as? String)]) + extra)
    }

    private func classifyChange(_ file: URL, as impact: String) throws {
        let response = try cli(file, ["show", "D014"])
        let item = try XCTUnwrap(response["item"] as? [String: Any])
        let code = impact == "implementation" ? [] : ["--expect-code", try XCTUnwrap(item["code_revision"] as? String)]
        _ = try cli(file, ["report", "D014", "--expect-title", try XCTUnwrap(item["title"] as? String),
                          "--expect-revision", try XCTUnwrap(item["revision"] as? String), "--no-sync",
                          "--summary", "已核对追加变更。", "--details", "根据变更和当前实现逐项确认影响范围。",
                          "--change-impact", impact] + code)
    }

    func testHumanIntegrationAndCodeFixRoundTripThroughOrdinaryContext() throws {
        try fixture { file in
            let id = "D014"
            func item() throws -> DItem { try DItemStore.currentItem(id: id, at: file) }
            XCTAssertEqual(try item().demandPhase, .developing)
            try report(file, stage: "development-complete")
            XCTAssertEqual(try item().demandPhase, .developmentComplete)
            try report(file, stage: "debug-testing")
            XCTAssertEqual(try item().demandPhase, .testing)
            try report(file, stage: "debug-page-ready", extra: ["--debug-page", "/test-console/existing"])
            XCTAssertEqual(try item().demandPhase, .testing)
            XCTAssertFalse(DItemStore.updateIntegration(id: id, action: .pass, at: file))
            try report(file, stage: "testing-passed")
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertFalse(try item().canAcceptDemand)
            XCTAssertTrue(FileMutator.setStatus(id: id, newStatusRaw: ItemStatus.suspended.rawValue, at: file))
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertFalse(DItemStore.updateIntegration(id: id, action: .pass, at: file))
            XCTAssertTrue(FileMutator.setStatus(id: id, newStatusRaw: ItemStatus.inProgress.rawValue, at: file))
            let issue = DemandWorkflow.Issue(id: UUID(), reproduction: "发送重复验券请求", expected: "返回原结果",
                actual: "第二次返回未知错误", evidence: "traceId: fixture-id\n![截图](</tmp/dboard-workflow-fixture.png>)")
            XCTAssertFalse(DemandWorkflow.Issue.note(" \n ").isValid)
            let screenshot = DemandWorkflow.Issue.note("![截图](</tmp/only-image.png>)")
            let note = DemandWorkflow.Issue.note("保存报错 traceId: note-id")
            XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .record(issue), at: file))
            for entry in [screenshot, note] {
                XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .record(entry), at: file))
            }
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertFalse(try XCTUnwrap(item().workflow?.issues.first).resolved)
            for options in [[], ["--full"]] {
                let context = try cli(file, ["context", id] + options)
                let text = try XCTUnwrap(context["context"] as? String)
                XCTAssertTrue(text.contains(note.evidence))
                XCTAssertTrue(text.contains(screenshot.evidence))
                for value in [issue.reproduction, issue.expected, issue.actual, "fixture-id", "复用已有 audi 页面"] {
                    XCTAssertTrue(text.contains(value), value)
                }
                XCTAssertEqual((context["images"] as? [[String: Any]])?.first?["path"] as? String, "/tmp/dboard-workflow-fixture.png")
            }
            try report(file, stage: "developing")
            XCTAssertEqual(try item().demandPhase, .developing)
            try "fix".write(to: file.deletingLastPathComponent().appendingPathComponent("ultra/fix.swift"), atomically: true, encoding: .utf8)
            try report(file, stage: "development-complete")
            try report(file, stage: "debug-page-ready")
            try report(file, stage: "testing-passed")
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertEqual(try item().execution?.debugPage, "/test-console/existing")
            XCTAssertFalse(try item().canAcceptDemand)
            XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .resolve(issue.id), at: file))
            XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .pass, at: file))
            XCTAssertEqual(try item().demandPhase, .waitingAcceptance)
            try report(file, stage: "development-complete")
            try report(file, stage: "debug-page-ready")
            try report(file, stage: "testing-passed")
            XCTAssertTrue(try item().canAcceptDemand)
            let context = try cli(file, ["context", id])
            XCTAssertFalse((context["context"] as? String ?? "").contains("## 未解决的联调问题"))
        }
    }

    func testUserCanConfirmCurrentIntegrationWhileOldAIVerificationStaysInvalid() throws {
        try fixture { file in
            let id = "D014"
            func item() throws -> DItem { try DItemStore.currentItem(id: id, at: file) }
            try report(file, stage: "developing")
            let oldExecution = try item().execution
            XCTAssertNotNil(DItemStore.appendChange(id: id, intent: "追加联调范围", at: file))
            XCTAssertEqual(try item().demandPhase, .changeReview)
            XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .confirmStarted, at: file))
            XCTAssertEqual(try item().demandStatusLabel, "进行中 · 联调中")
            XCTAssertEqual(try item().execution, oldExecution)
            XCTAssertTrue(try item().executionNeedsReview)
            XCTAssertFalse(try item().canAcceptDemand)
            let context = try cli(file, ["context", id])
            let state = try XCTUnwrap(context["item"] as? [String: Any])
            XCTAssertEqual(state["detail_status"] as? String, "联调中")
            XCTAssertEqual(state["change_review_pending"] as? Bool, true)
            XCTAssertFalse((context["context"] as? String ?? "").contains("当前范围的 AI 试调已交接"))
            XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .pass, at: file))
            XCTAssertTrue(try item().canAcceptDemand)
            let code = file.deletingLastPathComponent().appendingPathComponent("ultra/updated.swift")
            try "after human verification".write(to: code, atomically: true, encoding: .utf8)
            XCTAssertFalse(try item().canAcceptDemand)
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .pass, at: file))
            XCTAssertTrue(try item().canAcceptDemand)
            XCTAssertNotNil(DItemStore.appendChange(id: id, intent: "再次追加需求范围", at: file))
            XCTAssertEqual(try item().demandPhase, .changeReview)
            XCTAssertFalse(try item().canAcceptDemand)
        }
    }

    func testPublishedChangeShowsAIResponsibilityAndAtomicReviewKeepsHumanIntegration() throws {
        try fixture { file in
            func item() throws -> DItem { try DItemStore.currentItem(id: "D014", at: file) }
            try report(file, stage: "developing")
            XCTAssertNotNil(DItemStore.appendChange(id: "D014", intent: "APP入口已修复并发布", at: file))
            XCTAssertTrue(DItemStore.updateIntegration(id: "D014", action: .confirmStarted, at: file))
            func update(_ arguments: [String]) throws -> [String: Any] {
                let response = try cli(file, ["show", "D014"])
                let current = try XCTUnwrap(response["item"] as? [String: Any])
                return try cli(file, ["report", "D014", "--expect-title", try XCTUnwrap(current["title"] as? String),
                    "--expect-revision", try XCTUnwrap(current["revision"] as? String), "--no-sync"] + arguments)
            }
            _ = try update(["--release-add", "发布 tesla 服务"])
            let release = try update(["--release-done", "L001"])
            XCTAssertEqual((release["workflow_check"] as? [String: Any])?["complete"] as? Bool, false)
            XCTAssertTrue(try item().releasedVerificationPending)
            XCTAssertEqual(try item().executionLabel, "上线事项已完成 · AI核验记录待补")
            XCTAssertEqual(try item().demandPhase, .integrating)
            let show = try cli(file, ["show", "D014"])
            let code = try XCTUnwrap((show["item"] as? [String: Any])?["code_revision"] as? String)
            let saved = try update(["--change-impact", "implementation", "--stage", "development-complete",
                "--expect-code", code, "--summary", "已有实现和证据，补写当前核验。",
                "--details", "按当前APP入口和部署回读确认实现，完整短信链路仍待人工验证。"])
            XCTAssertEqual((saved["workflow_check"] as? [String: Any])?["complete"] as? Bool, true)
            let fresh = try item()
            XCTAssertFalse(fresh.changeReviewPending)
            XCTAssertFalse(fresh.executionNeedsReview)
            XCTAssertFalse(fresh.releasedVerificationPending)
            XCTAssertTrue(fresh.hasManualIntegration)
            XCTAssertEqual(fresh.demandPhase, .integrating)
            XCTAssertEqual(fresh.execution?.stage, .developmentComplete)
            XCTAssertNotNil(fresh.execution?.code)
            XCTAssertFalse(fresh.canAcceptDemand)
            XCTAssertTrue(fresh.releaseChecklist.items.allSatisfy(\.done))
        }
    }

    func testManualIntegrationCanStartFromDevelopmentCompleteWithoutAnAIDebugPage() throws {
        try fixture { file in
            func item() throws -> DItem { try DItemStore.currentItem(id: "D014", at: file) }
            try report(file, stage: "development-complete")
            let before = try item()
            XCTAssertNil(before.execution?.debugPage)
            XCTAssertFalse(before.canAcceptDemand)
            XCTAssertFalse(DItemStore.updateIntegration(id: before.id, action: .pass, at: file))
            XCTAssertTrue(DItemStore.updateIntegration(id: before.id, action: .confirmStarted, at: file))
            let integrating = try item()
            XCTAssertEqual(integrating.demandPhase, .integrating)
            XCTAssertEqual(integrating.execution, before.execution)
            XCTAssertFalse(integrating.canAcceptDemand)
            XCTAssertTrue(DItemStore.updateIntegration(id: before.id, action: .pass, at: file))
            let accepted = try item()
            XCTAssertEqual(accepted.demandPhase, .waitingAcceptance)
            XCTAssertEqual(accepted.execution, before.execution)
            XCTAssertTrue(accepted.canAcceptDemand)
            XCTAssertFalse(DItemStore.updateIntegration(id: before.id, action: .confirmStarted, at: file))
        }
    }

    func testManualIntegrationEntryDoesNotRequireAIStagesAndRejectsInactiveDemand() throws {
        for stage in ["developing", "debug-testing"] {
            try fixture { file in
                try report(file, stage: "development-complete")
                try report(file, stage: stage)
                let before = try DItemStore.currentItem(id: "D014", at: file)
                XCTAssertTrue(DItemStore.updateIntegration(id: before.id, action: .confirmStarted, at: file), stage)
                XCTAssertEqual(try DItemStore.currentItem(id: before.id, at: file).execution, before.execution)
                for status in [ItemStatus.suspended, .completed] {
                    XCTAssertTrue(FileMutator.setStatus(id: before.id, newStatusRaw: status.rawValue, at: file))
                    let unchanged = try Data(contentsOf: file)
                    XCTAssertFalse(DItemStore.updateIntegration(id: before.id, action: .confirmStarted, at: file))
                    XCTAssertFalse(DItemStore.updateIntegration(id: before.id, action: .pass, at: file))
                    XCTAssertEqual(try Data(contentsOf: file), unchanged)
                }
            }
        }
    }

    func testChangeClassificationRestoresOnlyApplicablePhasesAndPreservesPage() throws {
        try fixture { file in
            let id = "D014"
            let route = "/test-console/existing"
            func item() throws -> DItem { try DItemStore.currentItem(id: id, at: file) }
            try report(file, stage: "development-complete")
            try report(file, stage: "debug-page-ready", extra: ["--debug-page", route])
            try report(file, stage: "testing-passed")
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertTrue(DItemStore.updateIntegration(id: id, action: .pass, at: file))
            for (impact, phase) in [("none", DemandWorkflow.Phase.waitingAcceptance), ("acceptance", .waitingAcceptance), ("tests", .testing)] {
                let change = try XCTUnwrap(DItemStore.appendChange(id: id, intent: "追加范围：\(impact)", at: file))
                XCTAssertEqual(try item().status, .inProgress)
                XCTAssertEqual(try item().demandPhase, .changeReview)
                XCTAssertFalse(try item().canAcceptDemand)
                XCTAssertFalse(DItemStore.updateIntegration(id: id, action: .pass, at: file))
                let context = try cli(file, ["context", id, "--change", change.id])
                XCTAssertEqual((context["item"] as? [String: Any])?["detail_status"] as? String, "变更待核验")
                try classifyChange(file, as: impact)
                XCTAssertEqual(try item().demandPhase, phase)
                XCTAssertEqual(try item().execution?.debugPage, route)
            }
            try report(file, stage: "debug-page-ready")
            try report(file, stage: "testing-passed")
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertNotNil(DItemStore.appendChange(id: id, intent: "追加实现变更", at: file))
            try classifyChange(file, as: "implementation")
            XCTAssertEqual(try item().demandPhase, .developing)
            try report(file, stage: "development-complete")
            try report(file, stage: "debug-page-ready")
            try report(file, stage: "testing-passed")
            XCTAssertEqual(try item().demandPhase, .integrating)
            XCTAssertEqual(try item().execution?.debugPage, route)
            XCTAssertEqual(try item().changes.count, 4)
            XCTAssertFalse(try DemandOverview.render(String(contentsOf: file, encoding: .utf8)).contains("dboard-workflow"))
        }
    }

    @MainActor
    func testCodeChangesInvalidateCLIAndPanelWithoutChangingDemandScope() throws {
        try fixture { file in
            let code = file.deletingLastPathComponent().appendingPathComponent("ultra/service.swift")
            try "original implementation".write(to: code, atomically: true, encoding: .utf8)
            try report(file, stage: "development-complete")
            try report(file, stage: "debug-page-ready", extra: ["--debug-page", "/test-console/fixture"])
            try report(file, stage: "testing-passed")
            let before = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertFalse(before.executionNeedsReview)
            XCTAssertEqual(before.execution?.code?.count, 1)
            try "later implementation".write(to: code, atomically: true, encoding: .utf8)
            let after = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertEqual(after.executionScope, before.executionScope)
            XCTAssertEqual(after.execution, before.execution)
            XCTAssertTrue(after.executionNeedsReview)
            XCTAssertEqual(after.executionLabel, "代码已变更 · 需重新核验")
            XCTAssertTrue(AudiLocalTarget.canLaunch(after), "The existing page remains available for investigation")
            let vm = DBoardViewModel(loadCache: false)
            vm.items = CacheParser.parse(content: try String(contentsOf: file, encoding: .utf8)).items
            XCTAssertEqual(vm.items[0].executionLabel, "代码版本待核对")
            vm.refreshCodeReviews()
            let deadline = Date().addingTimeInterval(5)
            while vm.items[0].executionCodeReview == nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            XCTAssertEqual(vm.items[0].executionLabel, "代码已变更 · 需重新核验")
            try report(file, stage: "developing")
            XCTAssertEqual(try DItemStore.currentItem(id: "D014", at: file).execution?.debugPage, "/test-console/fixture")
        }
    }

    func testPythonReportsParseInSwiftAndScopeInvalidatesOnRequirementChange() throws {
        try fixture { file in
            try report(file, stage: "development-complete")
            var item = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertEqual(item.execution?.stage, .developmentComplete)
            XCTAssertFalse(item.executionNeedsReview, "Swift and Python must hash the same scope")
            XCTAssertEqual(item.title, "锁券后查询照片")
            try report(file, stage: "debug-page-ready", extra: ["--debug-page", "/test-console/lock-coupon"])
            try report(file, stage: "testing-passed", extra: ["--debug-url", "http://localhost:3000/test-console/lock-coupon"])
            item = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertEqual(item.status, .inProgress)
            XCTAssertEqual(item.execution?.stage, .testingPassed)
            XCTAssertEqual(item.execution?.debugPage, "/test-console/lock-coupon")
            XCTAssertFalse(item.executionNeedsReview)
            XCTAssertTrue(DItemStore.appendProgress(id: "D014", text: "补充交接，无需求变化。", at: file))
            XCTAssertFalse(try DItemStore.currentItem(id: "D014", at: file).executionNeedsReview)
            XCTAssertTrue(DItemStore.savePrompt(id: "D014", text: item.prompt + "\n新增查询失败时停止",
                                               expected: item.prompt, at: file))
            item = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertTrue(item.executionNeedsReview)
            XCTAssertEqual(item.executionLabel, "需求已变更 · 需重新核验")
            let show = try cli(file, ["show", "D014"])
            XCTAssertEqual((show["item"] as? [String: Any])?["execution_needs_review"] as? Bool, true)
        }
    }

    @MainActor
    func testCopyDebugInstructionIsShortReadsLatestAndPreservesClipboardOnFailure() throws {
        try fixture { file in
            let flow = BizMapViewModel(loadBackgroundData: false,
                projectStore: DevelopmentProjectStore(url: file.deletingLastPathComponent().appendingPathComponent("projects.json")))
            let vm = DBoardViewModel(loadCache: false, reqFlow: flow)
            let clipboard = NSPasteboard.withUniqueName()
            defer { clipboard.releaseGlobally() }
            XCTAssertTrue(vm.copyDebugTask("D014", at: file, pasteboard: clipboard))
            let copy = try XCTUnwrap(clipboard.string(forType: .string))
            XCTAssertTrue(copy.contains("--task debug-page"))
            XCTAssertTrue(copy.contains("/test-console"))
            XCTAssertLessThan(copy.count, 400)
            XCTAssertFalse(copy.contains("拆出锁券"))
            let old = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertTrue(DItemStore.savePrompt(id: "D014", text: old.prompt + "\n复制后追加的要求",
                                               expected: old.prompt, at: file))
            let response = try cli(file, ["context", "D014", "--task", "debug-page"])
            XCTAssertTrue((response["context"] as? String)?.contains("复制后追加的要求") == true)
            XCTAssertTrue((response["debug_instructions"] as? String)?.contains("CONSOLES") == true)
            XCTAssertFalse(vm.copyDebugTask("D999", at: file, pasteboard: clipboard))
            XCTAssertEqual(clipboard.string(forType: .string), copy)
            var source = try String(contentsOf: file, encoding: .utf8)
            source += "\n" + DemandExecution.prefix + "! -->"
            try source.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertFalse(vm.copyDebugTask("D014", at: file, pasteboard: clipboard))
            XCTAssertEqual(clipboard.string(forType: .string), copy)
        }
    }

    func testExecutionDoesNotLeakIntoRemoteOverviewAndSurvivesUserEdits() throws {
        try fixture { file in
            let original = try String(contentsOf: file, encoding: .utf8)
            let scope = DemandExecution.scopeHash(original.components(separatedBy: "\n"))
            try report(file, stage: "development-complete")
            let updated = try String(contentsOf: file, encoding: .utf8)
            let projection = try DemandOverview.render(updated)
            XCTAssertFalse(projection.contains("dboard-execution"))
            let old = try DItemStore.currentItem(id: "D014", at: file)
            var draft = DItemDraft(from: old)
            draft.desc = "用户修改了描述"
            // Standard editor must preserve execution metadata and mark its scope outdated.
            XCTAssertTrue(DItemStore.save(draft, original: old, at: file))
            let fresh = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertNotNil(fresh.execution)
            XCTAssertTrue(fresh.executionNeedsReview)
            XCTAssertNotEqual(fresh.executionScope, scope)
        }
    }

    func testSkipAndUndoPreserveExecutionEvidenceAndDoNotPublishPreference() throws {
        try fixture { file in
            try report(file, stage: "development-complete")
            try report(file, stage: "debug-page-ready", extra: ["--debug-page", "/test-console/lock-coupon"])
            let before = try DItemStore.currentItem(id: "D014", at: file)
            let oldSource = try String(contentsOf: file, encoding: .utf8)
            XCTAssertTrue(DItemStore.setDebugPageNotNeeded(id: "D014", value: true, expected: false, at: file))
            let skipped = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertTrue(skipped.debugPageNotNeeded)
            XCTAssertEqual(skipped.executionLabel, "无需调试页")
            XCTAssertEqual(skipped.execution, before.execution)
            XCTAssertEqual(skipped.executionScope, before.executionScope)
            XCTAssertFalse(skipped.executionNeedsReview)
            XCTAssertEqual(skipped.title, before.title)
            let newSource = try String(contentsOf: file, encoding: .utf8)
            XCTAssertEqual(try DemandOverview.hash(oldSource), try DemandOverview.hash(newSource))
            let show = try cli(file, ["show", "D014"])
            XCTAssertEqual((show["item"] as? [String: Any])?["debug_page_not_needed"] as? Bool, true)
            XCTAssertTrue(DItemStore.setDebugPageNotNeeded(id: "D014", value: false, expected: true, at: file))
            let restored = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertFalse(restored.debugPageNotNeeded)
            XCTAssertEqual(restored.execution, before.execution)
            XCTAssertEqual(restored.executionLabel, before.executionLabel)
        }
    }

    @MainActor
    func testLatestUserPreferenceOverridesAnEarlierDebugCopyAndSurvivesChanges() throws {
        try fixture { file in
            let flow = BizMapViewModel(loadBackgroundData: false,
                projectStore: DevelopmentProjectStore(url: file.deletingLastPathComponent().appendingPathComponent("projects.json")))
            let vm = DBoardViewModel(loadCache: false, reqFlow: flow)
            let clipboard = NSPasteboard.withUniqueName()
            defer { clipboard.releaseGlobally() }
            XCTAssertTrue(vm.copyDebugTask("D014", at: file, pasteboard: clipboard))
            let earlierCopy = clipboard.string(forType: .string)
            XCTAssertTrue(vm.setDebugPageNotNeeded("D014", value: true, at: file))
            XCTAssertFalse(vm.copyDebugTask("D014", at: file, pasteboard: clipboard))
            XCTAssertEqual(clipboard.string(forType: .string), earlierCopy)
            let context = try cli(file, ["context", "D014", "--task", "debug-page"])
            XCTAssertEqual((context["item"] as? [String: Any])?["debug_page_not_needed"] as? Bool, true)
            XCTAssertTrue((context["context"] as? String)?.contains("不创建或更新调试页") == true)
            XCTAssertFalse((context["debug_instructions"] as? String)?.contains("CONSOLES") == true)
            XCTAssertNotNil(DItemStore.appendChange(id: "D014", intent: "追加新的返回字段", at: file))
            var item = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertTrue(item.debugPageNotNeeded)
            var draft = DItemDraft(from: item)
            draft.desc = "编辑需求描述"
            XCTAssertTrue(DItemStore.save(draft, original: item, at: file))
            item = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertTrue(item.debugPageNotNeeded)
            let ordinary = try cli(file, ["context", "D014"])
            XCTAssertTrue((ordinary["context"] as? String)?.contains("用户调试页设置：无需调试页") == true)
            XCTAssertTrue(vm.setDebugPageNotNeeded("D014", value: false, at: file))
            XCTAssertTrue(vm.copyDebugTask("D014", at: file, pasteboard: clipboard))
            let restored = try cli(file, ["context", "D014", "--task", "debug-page"])
            XCTAssertTrue((restored["debug_instructions"] as? String)?.contains("CONSOLES") == true)
        }
    }

    func testUndoAfterNewChangeStillRequiresReviewAndCorruptPreferenceCannotBeOverwritten() throws {
        try fixture { file in
            try report(file, stage: "development-complete")
            try report(file, stage: "debug-page-ready", extra: ["--debug-page", "/test-console/lock-coupon"])
            XCTAssertTrue(DItemStore.setDebugPageNotNeeded(id: "D014", value: true, expected: false, at: file))
            XCTAssertNotNil(DItemStore.appendChange(id: "D014", intent: "新增锁券参数", at: file))
            XCTAssertTrue(DItemStore.setDebugPageNotNeeded(id: "D014", value: false, expected: true, at: file))
            let restored = try DItemStore.currentItem(id: "D014", at: file)
            XCTAssertTrue(restored.executionNeedsReview)
            XCTAssertEqual(restored.execution?.debugPage, "/test-console/lock-coupon")
            var source = try String(contentsOf: file, encoding: .utf8)
            source += "\n" + DemandDebugPagePolicy.prefix + "broken -->"
            try source.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try DItemStore.currentItem(id: "D014", at: file))
            XCTAssertFalse(DItemStore.setDebugPageNotNeeded(id: "D014", value: true, expected: false, at: file))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), source)
        }
    }
}
