# SPDX-License-Identifier: GPL-3.0-only
"""Static wiring checks for the wallpaper catalog load flow.

Regression (device report 2026-12-22, build 58000061): the
user flipped the "enable catalog source" toggle on, left the
URL field empty, tapped Load, and got "catalog source is off;
no network request made" — the toggle visibly ON. Root cause:
the toggle/URL were in-memory drafts; only the Save button
persisted them, while fetchCatalog read the persisted flag.

Pins the fix so a merge cannot silently reintroduce it:
- Load persists the current draft first (commitDraft), then
  fetches; Save uses the same commit path;
- commitDraft validates before writing, so a bad draft never
  lands half-saved;
- the failure copy is split by cause — off / empty URL /
  malformed URL / transport / HTTP status / oversize /
  undecodable content — and the old lumped, self-contradictory
  messages are gone.
"""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ENGINE = ROOT / "LilaShift" / "WallpaperCatalogIncrement.swift"
VIEW = ROOT / "LilaShift" / "WallpaperCatalogView.swift"


def read(path):
    return path.read_text(encoding="utf-8")


def body_of(source, start_marker, end_marker):
    start = source.index(start_marker)
    end = source.index(end_marker, start)
    return source[start:end]


class WallpaperCatalogLoadWiringTests(unittest.TestCase):
    def test_load_auto_saves_draft_before_fetch(self):
        view = read(VIEW)
        load = body_of(view, "func loadCatalog()", "func download(")
        self.assertIn("WallpaperCatalogSource.commitDraft(", load)
        # The commit must come before the fetch inside Load.
        self.assertLess(load.index("commitDraft("),
                        load.index("fetchCatalog()"))

    def test_save_uses_same_commit_path(self):
        view = read(VIEW)
        save = body_of(view, "func saveSource()", "func loadCatalog()")
        self.assertIn("WallpaperCatalogSource.commitDraft(", save)

    def test_commit_validates_before_writing(self):
        engine = read(ENGINE)
        commit = body_of(engine, "static func commitDraft",
                         "static func decodeCatalog")
        self.assertIn("if enabled", commit)
        self.assertLess(commit.index("validatedSourceURL(urlText)"),
                        commit.index("setEnabled(enabled)"))

    def test_failure_copy_split_by_cause(self):
        engine = read(ENGINE)
        fetch = body_of(engine, "static func fetchCatalog()",
                        "static func downloadPack")
        # Source off: says to turn the switch on, not a bare blame.
        self.assertIn("目录源未开启。请先打开", fetch)
        # Empty vs malformed URL are distinct failures.
        self.assertIn("目录地址还没填", engine)
        self.assertIn("目录地址格式不对", engine)
        # Transport failure reports the real underlying reason.
        self.assertIn("联网失败：", fetch)
        self.assertIn("error.localizedDescription", fetch)
        # HTTP status is reported with its code.
        self.assertIn("目录源返回 HTTP", fetch)
        # Oversize and undecodable content are their own branches.
        self.assertIn("目录文件过大", fetch)
        self.assertIn("目录内容解析失败", fetch)

    def test_old_contradictory_copy_is_gone(self):
        engine = read(ENGINE)
        self.assertNotIn("壁纸目录源未开启，未联网", engine)
        self.assertNotIn("目录源必须是 https 地址且不含账号密码，未保存", engine)
        self.assertNotIn("目录源返回异常，未载入", engine)
        self.assertNotIn("目录源未开启或地址无效", engine)

    def test_download_guard_split(self):
        engine = read(ENGINE)
        download = body_of(engine, "static func downloadPack",
                           "\n}\n")
        self.assertIn("目录源已关闭，未下载", download)
        self.assertIn("该条目的壁纸地址无效", download)


if __name__ == "__main__":
    unittest.main()
