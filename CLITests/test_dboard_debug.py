import base64
import json
import unittest
import test_dboard_ai as base
module = base.module


class DebugTaskTests(unittest.TestCase):
    def setUp(self):
        base.FeedbackTests.setUp(self)
        path = base.FeedbackTests.repo(self, "repo")
        base.subprocess.run(["git", "-C", str(path), "-c", "user.name=DBoard Test", "-c", "user.email=test@example.invalid",
                             "commit", "--allow-empty", "-qm", "测试初始提交"], check=True)
        self.call(*self.args(self.show(), "--repo", str(path)))
    tearDown = base.FeedbackTests.tearDown
    call = base.FeedbackTests.call
    show = base.FeedbackTests.show
    args = base.FeedbackTests.args
    repo = base.FeedbackTests.repo

    def milestone(self, stage, *extra, success=True):
        return self.call(*self.args(self.show(), "--summary", "本轮核验结果已反馈。",
            "--details", "根据真实接口核对业务步骤；测试环境与尚未验证的内容见本轮结论。",
            "--stage", stage, *extra), success=success)

    def test_debug_context_reads_latest_changes_and_explicit_page_scope(self):
        initial = self.call("context", "D014", "--task", "debug-page")
        self.assertEqual(initial["task"], "debug-page")
        self.assertIn("不因开发已完成就结束", initial["context"])
        self.assertIn("/Users/zz/work/code/audi", initial["debug_instructions"])
        self.assertIn("CONSOLES", initial["debug_instructions"])
        self.assertIn("dubboInvoke", initial["debug_instructions"])
        self.assertIn("最终内部／外部联调由用户协调进行", initial["context"])
        self.assertIn("未测及原因", initial["debug_instructions"])
        self.assertIn("不能将局部测试通过写成整体联调完成", initial["context"])
        self.milestone("development-complete")
        self.call(*self.args(self.show(), "--summary", "开发完成，待验收。"))
        change = {"id": "C001", "createdAt": "2026-11-03T10:00:00Z", "intent": "补充查询失败时不锁券"}
        # Use the existing validated change format from the CLI contract.
        changes = [change]
        encoded = base64.b64encode(json.dumps(changes, ensure_ascii=False).encode()).decode()
        text = self.cache.read_text()
        text = text.replace("- **进度**：", "- **变更咒言**：\n    <!-- dboard-changes:v1:" + encoded + " -->\n    ### C001 · 2026-11-03T10:00:00Z\n    补充查询失败时不锁券\n- **进度**：", 1)
        self.cache.write_text(text)
        latest = self.call("context", "D014", "--task", "debug-page")
        self.assertIn("补充查询失败时不锁券", latest["context"])
        self.assertTrue(latest["item"]["execution_needs_review"])
        self.assertIn("开发完成，待验收", latest["context"])
        ordinary = self.call("context", "D014")
        self.assertIn("不改代码、不自行扩展需求", ordinary["context"])
        self.assertIn("/test-console", ordinary["debug_instructions"])
        self.assertEqual(ordinary["item"]["detail_status"], "变更待核验")
        self.assertIn("本轮须核对待核验变更", ordinary["context"])
        self.assertIn("report --change-impact", ordinary["context"])
        self.assertIn("追加变更核验", ordinary["feedback_instructions"])
        compact = base.subprocess.check_output([base.sys.executable, str(base.CLI), "--cache", str(self.cache),
                                              "context", "D014", "--change", "C001"], text=True)
        self.assertIn("本轮须核对待核验变更", json.loads(compact)["context"])
        self.assertNotIn("本轮须核对待核验变更", self.call("context", "D014", "--task", "code-review")["context"])
        self.assertEqual(self.call("context", "D014", "--task", "debug-page", "--change", "C001", success=False)["error"]["code"],
                         "INVALID_ARGUMENT")

        lines, newline, start, end = module.read_task(self.cache, "D014")
        block = lines[start:end]
        module.store_workflow(block, {"scopeHash": self.show()["execution"]["scope_hash"],
            "humanPhase": "联调中", "manualIntegrationScope": module.execution_scope(block),
            "returnToIntegration": False, "issues": []})
        lines[start:end] = block
        self.cache.write_text(newline.join(lines))
        self.call(*self.args(self.show(), "--summary", "[C001] 已推送并发布预发。",
            "--defer-verification", "仅完成发布，最新范围的接口验证仍待补齐"))
        manual = self.call("context", "D014")
        self.assertEqual(manual["item"]["detail_status"], "联调中")
        self.assertTrue(manual["item"]["change_review_pending"])
        self.assertIn("本轮须核对待核验变更", manual["context"])
        saved = self.call(*self.args(self.show(), "--change-impact", "implementation",
            "--summary", "[C001] 已核对实现影响。", "--details", "对照锁券失败处理和预发验证记录确认实现受影响。"))
        self.assertTrue(saved["local_saved"])
        self.assertFalse(saved["item"]["change_review_pending"])
        self.assertNotIn("本轮须核对待核验变更", self.call("context", "D014")["context"])

    def pending_change(self, manual=False):
        lines, newline, start, end = module.read_task(self.cache, "D014")
        block = lines[start:end]
        old_scope = module.execution_scope(block)
        changes = [{"id": "C001", "createdAt": "2026-12-03T02:20:34Z", "intent": "改用APP提交接口"}]
        encoded = base64.b64encode(json.dumps(changes, ensure_ascii=False).encode()).decode()
        block[1:1] = ["- **变更咒言**：", "    <!-- dboard-changes:v1:" + encoded + " -->",
                      "    ### C001 · 2026-12-03T02:20:34Z", "    改用APP提交接口"]
        workflow = {"scopeHash": old_scope, "returnToIntegration": False, "issues": []}
        if manual:
            workflow.update(humanPhase="联调中", manualIntegrationScope=module.execution_scope(block))
        module.store_workflow(block, workflow)
        lines[start:end] = block
        self.cache.write_text(newline.join(lines))

    def test_stale_verification_cannot_be_silently_skipped_by_release_progress(self):
        self.milestone("developing")
        self.pending_change(manual=True)
        self.call(*self.args(self.show(), "--release-add", "发布 tesla 服务"))
        before = self.cache.read_bytes()
        failed = self.call(*self.args(self.show(), "--release-done", "L001",
            "--summary", "服务已经发布线上。", "--details", "只记录实际发布。"), success=False)
        self.assertEqual(failed["error"]["code"], "VERIFICATION_REQUIRED")
        self.assertEqual(self.cache.read_bytes(), before)
        saved = self.call(*self.args(self.show(), "--release-done", "L001",
            "--summary", "服务已经发布线上，核验待补。",
            "--details", "本轮只有发布结果，尚缺最新范围验证证据。",
            "--defer-verification", "缺少最新范围验证证据，本轮仅记录发布结果"))
        self.assertTrue(saved["local_saved"])
        self.assertTrue(saved["item"]["change_review_pending"])
        self.assertEqual(saved["item"]["detail_status"], "联调中")
        self.assertFalse(saved["workflow_check"]["complete"])
        self.assertTrue(saved["workflow_check"]["release_complete"])
        self.assertEqual(saved["workflow_check"]["required_actions"][0]["kind"], "change-review")
        self.assertIn("AI", saved["workflow_check"]["required_actions"][0]["message"])
        self.assertEqual(saved["workflow_check"]["deferred_reason"], "缺少最新范围验证证据，本轮仅记录发布结果")
        self.assertIn("最新范围验证证据", saved["item"]["verification_deferral"]["reason"])
        context = self.call("context", "D014")
        self.assertFalse(context["workflow_check"]["complete"])
        self.assertIn("上线事项已全部完成", context["context"])

    def test_already_implemented_change_can_be_verified_atomically_without_resetting_human_phase(self):
        self.milestone("developing")
        self.pending_change(manual=True)
        before = self.show()
        args = self.args(before, "--change-impact", "implementation", "--stage", "development-complete",
            "--summary", "变更已有实现，已核对当前代码及证据。", "--details", "APP入口与验证结果匹配。",
            "--event-id", "atomic-change-review")
        saved = self.call(*args)
        self.assertFalse(saved["item"]["change_review_pending"])
        self.assertFalse(saved["item"]["execution_needs_review"])
        self.assertEqual(saved["item"]["execution"]["stage"], "development-complete")
        self.assertIsNotNone(saved["item"]["execution"]["code"])
        self.assertTrue(saved["item"]["manual_integration"])
        self.assertEqual(saved["item"]["detail_status"], "联调中")
        self.assertTrue(saved["workflow_check"]["complete"])
        self.assertIsNone(saved["item"]["verification_deferral"])
        original = self.cache.read_bytes()
        self.assertTrue(self.call(*args)["duplicate"])
        self.assertEqual(self.cache.read_bytes(), original)

    def test_atomic_change_review_checks_code_and_cannot_claim_unverified_testing(self):
        self.milestone("developing")
        self.pending_change(manual=True)
        before = self.cache.read_bytes()
        for stage, code, error in (("development-complete", "0" * 64, "CODE_REVISION_CONFLICT"),
                                   ("testing-passed", self.show()["code_revision"], "INVALID_ARGUMENT")):
            result = self.call(*self.args(self.show(), "--change-impact", "implementation",
                "--stage", stage, "--expect-code", code, "--summary", "核对变更。",
                "--details", "不能跳过实际代码和页面核验。"), success=False)
            self.assertEqual(result["error"]["code"], error)
            self.assertEqual(self.cache.read_bytes(), before)

    def test_deferral_is_not_a_verification_and_is_bound_to_scope_and_code(self):
        self.milestone("developing")
        self.pending_change()
        saved = self.call(*self.args(self.show(), "--summary", "保留本轮真实进度。",
            "--defer-verification", "缺少登录态实际响应"))
        self.assertFalse(saved["workflow_check"]["complete"])
        self.assertTrue(saved["item"]["change_review_pending"])
        before = self.cache.read_bytes()
        conflicting = self.call(*self.args(self.show(), "--summary", "不能同时通过和延期。",
            "--details", "测试参数冲突。", "--stage", "development-complete",
            "--defer-verification", "缺证据"), success=False)
        self.assertEqual(conflicting["error"]["code"], "INVALID_ARGUMENT")
        self.assertEqual(self.cache.read_bytes(), before)
        self.cache.write_text(self.cache.read_text().replace("改用APP提交接口", "改用APP提交接口并补充参数"))
        # Rebuild the encoded change so that its original text remains authoritative.
        lines, newline, start, end = module.read_task(self.cache, "D014")
        block = lines[start:end]
        change = [{"id": "C001", "createdAt": "2026-12-03T02:20:34Z", "intent": "改用APP提交接口并补充参数"}]
        encoded = base64.b64encode(json.dumps(change, ensure_ascii=False).encode()).decode()
        index = next(i for i, line in enumerate(block) if line.startswith("    <!-- dboard-changes:v1:"))
        block[index] = "    <!-- dboard-changes:v1:" + encoded + " -->"
        lines[start:end] = block
        self.cache.write_text(newline.join(lines))
        self.assertIsNone(self.call("context", "D014")["workflow_check"]["deferred_reason"])

    def test_atomic_review_does_not_keep_human_phase_with_open_integration_issue(self):
        self.milestone("developing")
        self.pending_change(manual=True)
        lines, newline, start, end = module.read_task(self.cache, "D014")
        block = lines[start:end]
        workflow = module.workflow_state(block)
        workflow["issues"] = [{"id": "11111111-1111-1111-1111-111111111111",
            "reproduction": "重放提交", "expected": "正常响应", "actual": "仍报错", "evidence": "", "resolved": False}]
        module.store_workflow(block, workflow)
        lines[start:end] = block
        self.cache.write_text(newline.join(lines))
        result = self.call(*self.args(self.show(), "--summary", "开发核验完成，待问题复测。",
            "--details", "当前代码已核对，人工问题仍未复测。", "--change-impact", "implementation",
            "--stage", "development-complete"))
        self.assertFalse(result["item"]["manual_integration"])
        self.assertEqual(result["item"]["detail_status"], "开发完成")
        self.assertFalse(result["item"]["integration_issues"][0]["resolved"])

    def test_release_only_feedback_keeps_evidence_and_returns_outstanding_actions(self):
        self.milestone("developing")
        self.pending_change()
        self.call(*self.args(self.show(), "--release-add", "发布 canary 服务"))
        saved = self.call(*self.args(self.show(), "--release-done", "L001"))
        self.assertTrue(saved["local_saved"])
        self.assertTrue(saved["item"]["release_checklist"]["items"][0]["done"])
        self.assertTrue(saved["item"]["change_review_pending"])
        self.assertFalse(saved["workflow_check"]["complete"])
        self.assertTrue(saved["workflow_check"]["release_complete"])

    def test_fault_handoff_and_feedback_preserve_page_and_user_state(self):
        self.milestone("development-complete")
        self.milestone("debug-page-ready", "--debug-page", "/test-console/coupon")
        self.milestone("testing-passed")
        context = self.call("context", "D014")
        self.assertIn("用户在复制指令后补充的联调报错", context["context"])
        self.assertIn("填写区留空", context["feedback_instructions"])
        self.milestone("developing")
        self.assertEqual(self.show()["execution"]["debug_page"], "/test-console/coupon")
        self.assertEqual(self.show()["status"], "进行中")
        self.milestone("development-complete")
        self.milestone("debug-page-ready")
        self.assertEqual(self.show()["execution"]["debug_page"], "/test-console/coupon")

    def test_milestones_roundtrip_do_not_complete_user_state(self):
        result = self.milestone("debug-page-ready", "--debug-page", "/test-console/coupon", success=False)
        self.assertEqual(result["error"]["code"], "DEVELOPMENT_NOT_VERIFIED")
        self.milestone("development-complete")
        result = self.milestone("testing-passed", success=False)
        self.assertEqual(result["error"]["code"], "DEBUG_PAGE_NOT_READY")
        audi = self.repo("audi")
        base.subprocess.run(["git", "-C", str(audi), "-c", "user.name=DBoard Test", "-c", "user.email=test@example.invalid",
                             "commit", "--allow-empty", "-qm", "调试页初始提交"], check=True)
        self.call(*self.args(self.show(), "--repo", str(audi)))
        self.milestone("debug-page-ready", "--debug-page", "/test-console/coupon")
        result = self.milestone("testing-passed", "--debug-url", "https://audi.example/test-console/coupon")
        item = result["item"]
        self.assertEqual(item["status"], "进行中")
        self.assertEqual(item["execution"]["stage"], "testing-passed")
        self.assertEqual(item["execution"]["debug_page"], "/test-console/coupon")
        self.assertFalse(item["execution_needs_review"])
        self.assertIn("已记录调试模块", self.call("context", "D014")["context"])
        before = self.cache.read_bytes()
        invalid = self.milestone("testing-passed", "--debug-page", "/other-module", success=False)
        self.assertEqual(invalid["error"]["code"], "DEBUG_PAGE_NOT_READY")
        self.assertEqual(self.cache.read_bytes(), before)

    def test_requirement_edits_invalidate_results_but_progress_and_git_do_not(self):
        self.milestone("development-complete")
        self.milestone("debug-page-ready", "--debug-page", "/third-test")
        self.milestone("testing-passed")
        old_hash = self.show()["execution"]["scope_hash"]
        self.call(*self.args(self.show(), "--summary", "补充交接说明，待用户验收。", "--repo", str(self.repo())))
        self.assertFalse(self.show()["execution_needs_review"])
        for before, after in (("拆出锁券", "拆出锁券并查照片"), ("原始描述", "新增需求说明")):
            with self.subTest(scope=after):
                original = self.cache.read_text()
                self.cache.write_text(original.replace(before, after))
                self.assertTrue(self.show()["execution_needs_review"])
                self.assertEqual(self.show()["execution"]["scope_hash"], old_hash)
                self.assertIn("需重新核验", self.call("context", "D014", "--task", "debug-page")["context"])
                bytes_before = self.cache.read_bytes()
                self.milestone("testing-passed", success=False)
                self.assertEqual(self.cache.read_bytes(), bytes_before)
                self.cache.write_text(original)
        self.milestone("developing")
        self.assertEqual(self.show()["execution"]["stage"], "developing")

    def test_invalid_arguments_and_corrupt_metadata_never_write(self):
        for extra in (("--stage", "development-complete"), ("--debug-page", "/page"),
                      ("--stage", "development-complete", "--summary", "无依据")):
            original = self.cache.read_bytes()
            self.call(*self.args(self.show(), *extra), success=False)
            self.assertEqual(self.cache.read_bytes(), original)
        self.milestone("development-complete")
        for page, url in (("//example/path", None), ("/valid", "file:///valid"),
                          ("/valid", "https://user:pw@example/valid"), ("/valid", "https://example/other"),
                          ("/valid", "https://example:99999/valid")):
            original = self.cache.read_bytes()
            extra = ["--debug-page", page] + (["--debug-url", url] if url else [])
            self.milestone("debug-page-ready", *extra, success=False)
            self.assertEqual(self.cache.read_bytes(), original)
        self.cache.write_text(self.cache.read_text().replace(module.EXECUTION_PREFIX, module.EXECUTION_PREFIX + "!"))
        original = self.cache.read_bytes()
        self.assertEqual(self.call("show", "D014", success=False)["error"]["code"], "INVALID_EXECUTION_DATA")
        self.call("context", "D014", "--task", "debug-page", success=False)
        self.assertEqual(self.cache.read_bytes(), original)

    def test_milestone_retry_is_idempotent_and_revision_conflicts_fail(self):
        args = self.args(self.show(), "--stage", "development-complete", "--summary", "开发已核验。",
                         "--details", "实际接口及关键错误分支均已核对。", "--event-id", "debug-verified")
        self.call(*args)
        original = self.cache.read_bytes()
        self.assertTrue(self.call(*args)["duplicate"])
        self.assertEqual(self.cache.read_bytes(), original)
        self.assertEqual(self.call(*args[:-1], "different-event", success=False)["error"]["code"], "REVISION_CONFLICT")
