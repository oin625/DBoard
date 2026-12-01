import json
from pathlib import Path
import subprocess
import sys
import unittest
import test_dboard_ai as base

artifacts = base.module.dboard_artifacts


class ArtifactTests(unittest.TestCase):
    setUp = base.FeedbackTests.setUp
    tearDown = base.FeedbackTests.tearDown

    def call(self, *args, success=True):
        result = subprocess.run([sys.executable, str(base.CLI), "--cache", str(self.cache), *args],
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return json.loads(result.stdout)

    def test_context_returns_same_paths_in_all_modes_without_creating_or_scanning(self):
        before = self.cache.read_bytes()
        root = self.root.resolve() / "dboard-artifacts" / "D014"
        for extra in ((), ("--full",), ("--task", "debug-page"), ("--task", "technical-plan"),
                      ("--task", "code-review")):
            with self.subTest(extra=extra):
                result = self.call("context", "D014", *extra)
                value = result["artifacts"]
                self.assertEqual(value["directory"], str(root))
                self.assertEqual(value["directories"]["temporary"], str(root / "tmp"))
                self.assertEqual(result["item"]["artifacts"], value)
                self.assertIn("artifacts prepare D014", value["commands"]["prepare"])
                self.assertIn("artifacts list D014", value["commands"]["list"])
                self.assertTrue(value["files_deferred"])
                self.assertNotIn("files", value)
                self.assertFalse(root.exists())
        self.assertEqual(self.call("show", "D014")["item"]["artifacts"]["directory"], str(root))
        self.assertEqual(self.cache.read_bytes(), before)

    def test_prepare_is_idempotent_retains_legacy_files_and_task_state(self):
        legacy = self.root / "dboard-investigations" / "D014" / "evidence.json"
        legacy.parent.mkdir(parents=True)
        legacy.write_text("original evidence")
        before = self.cache.read_bytes()
        result = self.call("artifacts", "prepare", "D014")
        value = result["artifacts"]
        for path in value["directories"].values():
            self.assertTrue(Path(path).is_dir())
        evidence = Path(value["directories"]["evidence"]) / "result.json"
        evidence.write_text("retained")
        self.assertEqual(self.call("artifacts", "prepare", "D014"), result)
        self.assertEqual(evidence.read_text(), "retained")
        self.assertEqual(legacy.read_text(), "original evidence")
        self.assertEqual(self.cache.read_bytes(), before)

    def test_list_is_lazy_paginated_and_does_not_follow_links(self):
        missing = self.call("artifacts", "list", "D014")
        self.assertFalse(missing["exists"])
        self.assertFalse((self.root / "dboard-artifacts").exists())
        root = Path(self.call("artifacts", "prepare", "D014")["artifacts"]["directory"])
        for index in range(3):
            (root / "evidence" / (str(index) + ".txt")).write_text("private contents")
        (root / "evidence" / "link.txt").symlink_to(self.cache)
        (root / "docs" / "other-task").symlink_to(self.root, target_is_directory=True)
        first = self.call("artifacts", "list", "D014", "--limit", "2")
        self.assertTrue(first["has_more"])
        self.assertEqual(first["next_offset"], 2)
        second = self.call("artifacts", "list", "D014", "--limit", "2", "--offset", "2")
        self.assertFalse(second["has_more"])
        self.assertEqual([row["relative_path"] for row in first["files"] + second["files"]],
                         ["evidence/0.txt", "evidence/1.txt", "evidence/2.txt"])
        self.assertNotIn("private contents", json.dumps(first))
        error = self.call("artifacts", "list", "D014", "--limit", "0", success=False)
        self.assertEqual(error["error"]["code"], "INVALID_ARGUMENT")

    def test_migration_summary_is_visible_without_loading_full_file_mapping(self):
        value = self.call("artifacts", "prepare", "D014")["artifacts"]
        note = Path(value["directories"]["documents"]) / "file-migrations.json"
        note.write_text(json.dumps({"version": 1, "records": [{
            "id": "fixture", "at": "2026-11-26T12:00:00+08:00", "summary": "已归集2份旧过程文件。",
            "details": "旧路径保留跳转；只整理资料。", "file_count": 2,
            "files": [{"source": "/legacy/private-input.json", "target": "/new/private-input.json"}]
        }]}))
        before = self.cache.read_bytes()
        result = self.call("context", "D014")
        self.assertEqual(result["artifacts"]["migration"]["file_count"], 2)
        self.assertIn("已归集2份旧过程文件", result["context"])
        self.assertEqual(result["artifacts"]["migration"]["record_path"], str(note))
        self.assertNotIn("files", result["artifacts"]["migration"])
        self.assertNotIn("/legacy/private-input", result["context"])
        self.assertEqual(self.cache.read_bytes(), before)
        note.write_text("[]")
        result = self.call("context", "D014")
        self.assertIn("migration_error", result["artifacts"])
        self.assertEqual(note.read_text(), "[]")

    def test_unknown_or_invalid_task_never_creates_a_directory(self):
        for task in ("D999", "../D014", "T007"):
            self.call("artifacts", "prepare", task, success=False)
        self.assertFalse((self.root / "dboard-artifacts").exists())

    def test_conflicting_or_linked_destination_is_preserved(self):
        root = self.root.resolve() / "dboard-artifacts" / "D014"
        root.mkdir(parents=True)
        (root / "docs").write_text("keep me")
        error = self.call("artifacts", "prepare", "D014", success=False)
        self.assertEqual(error["error"]["code"], "ARTIFACT_PATH_CONFLICT")
        self.assertEqual((root / "docs").read_text(), "keep me")
        self.assertFalse((root / "tmp").exists())
        (root / "docs").unlink()
        (root / "docs").symlink_to(self.root, target_is_directory=True)
        self.call("artifacts", "prepare", "D014", success=False)
        self.assertFalse((self.root / "tmp").exists())

    def test_incident_and_new_demand_have_separate_directories(self):
        self.cache.write_text(self.before + "\n### P001【fixture】线上异常 #进行中 #线上排查\n"
                              "- **描述**：查订单错误\n\n### D015【fixture】第二版 #待开始\n- **描述**：新改造\n")
        original = self.call("artifacts", "prepare", "D014")["artifacts"]
        incident = self.call("context", "P001")["artifacts"]
        next_version = self.call("context", "D015")["artifacts"]
        self.assertEqual(Path(incident["directory"]).name, "P001")
        self.assertEqual(Path(next_version["directory"]).name, "D015")
        self.assertEqual(len({original["directory"], incident["directory"], next_version["directory"]}), 3)

    def test_archive_snapshot_uses_same_directory_and_exact_read_commands(self):
        before = self.cache.read_bytes()
        root = self.root.resolve() / "dboard-artifacts" / "D014"
        archive = self.root / "dboard-archive-cache.md"
        archive.write_text(self.before.replace("#进行中", "#已完成", 1))
        self.cache = archive
        result = self.call("context", "D014", "--task", "code-review")
        self.assertEqual(result["artifacts"]["directory"], str(root))
        for command in result["artifacts"]["commands"].values():
            self.assertIn("--archive-revision " + result["item"]["revision"], command)
        result = self.call("--archive-revision", result["item"]["revision"], "artifacts", "prepare", "D014")
        self.assertTrue(Path(result["artifacts"]["directory"]).is_dir())
        self.assertEqual((self.root / "cache.md").read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
