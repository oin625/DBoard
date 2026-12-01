"""One local directory per DBoard task; context only describes it, never scans or creates it."""
import json
import os
from pathlib import Path
import re


class ArtifactError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code


def directory(cache, task_id):
    if not re.fullmatch(r"[DP][0-9]{3,}", task_id):
        raise ArtifactError("INVALID_ID", "请使用准确的需求或排查编号")
    return Path(cache).expanduser().resolve().parent / "dboard-artifacts" / task_id


def describe(cache, task_id):
    root = directory(cache, task_id)
    result = {
        "version": 1,
        "task_id": task_id,
        "directory": str(root),
        "directories": {
            "temporary": str(root / "tmp"),
            "evidence": str(root / "evidence"),
            "documents": str(root / "docs"),
        },
        "files_deferred": True,
    }
    record = migration_path(cache, task_id)
    if record.is_file():
        try:
            result["migration"] = read_migration(record)
        except (OSError, ValueError, KeyError, TypeError):
            result["migration_error"] = "资料迁移记录无法读取，原文件已保留"
    return result


def migration_path(cache, task_id):
    return directory(cache, task_id) / "docs" / "file-migrations.json"


def read_migration(path):
    path = Path(path)
    if path.is_symlink() or path.stat().st_size > 2_000_000:
        raise ValueError("Invalid migration record")
    value = json.loads(path.read_text(encoding="utf-8"))
    if (not isinstance(value, dict) or value.get("version") != 1
            or not isinstance(value.get("records"), list) or not value["records"]):
        raise ValueError("Invalid migration record")
    row = value["records"][-1]
    if not isinstance(row, dict):
        raise ValueError("Invalid migration record")
    if not all(isinstance(row[key], str) and row[key].strip() for key in ("id", "at", "summary", "details")):
        raise ValueError("Incomplete migration record")
    if type(row["file_count"]) is not int or row["file_count"] < 1:
        raise ValueError("Invalid file count")
    return {key: row[key] for key in ("id", "at", "summary", "details", "file_count")} | {"record_path": str(path)}


def _check_directory(path):
    if path.is_symlink() or (path.exists() and not path.is_dir()):
        raise ArtifactError("ARTIFACT_PATH_CONFLICT", "过程文件目录被文件或符号链接占用，请先核对：" + str(path))


def _check_root(root):
    _check_directory(root.parent)
    _check_directory(root)


def prepare(cache, task_id):
    root = directory(cache, task_id)
    _check_root(root)
    targets = [root.parent, root, root / "tmp", root / "evidence", root / "docs"]
    # Check all destinations before making anything; never replace existing data.
    for path in targets:
        _check_directory(path)
    for path in targets:
        path.mkdir(mode=0o700, parents=True, exist_ok=True)
    return describe(cache, task_id)


def list_files(cache, task_id, limit=100, offset=0):
    if not 1 <= limit <= 200 or offset < 0:
        raise ArtifactError("INVALID_ARGUMENT", "请使用1到200之间的limit和非负offset")
    root = directory(cache, task_id)
    _check_root(root)
    result = {"artifacts": describe(cache, task_id), "exists": root.exists(),
              "files": [], "has_more": False, "next_offset": None}
    if not root.exists():
        return result
    skipped = 0

    def walk_error(error):
        raise error

    # Read file metadata on demand only. Never follow links into another task or a repository.
    for parent, folders, names in os.walk(root, followlinks=False, onerror=walk_error):
        folders[:] = sorted(name for name in folders if not (Path(parent) / name).is_symlink())
        for name in sorted(names):
            path = Path(parent) / name
            if name == ".DS_Store" or path.is_symlink() or not path.is_file():
                continue
            if skipped < offset:
                skipped += 1
                continue
            if len(result["files"]) == limit:
                result["has_more"] = True
                result["next_offset"] = offset + limit
                return result
            info = path.stat()
            result["files"].append({"path": str(path), "relative_path": str(path.relative_to(root)),
                                    "bytes": info.st_size})
    return result
