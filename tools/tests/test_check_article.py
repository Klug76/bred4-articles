#!/usr/bin/env python3
"""Tests for tools/check_article.py."""

import base64
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import check_article  # noqa: E402

PNG_1X1 = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8"
    "/x8AAusB9Wl2nWQAAAAASUVORK5CYII="
)


def write_article(root, text, config=None, files=None):
    article_dir = root / "articles" / "test"
    article_dir.mkdir(parents=True)
    (article_dir / "article.md").write_text(text, encoding="utf-8")
    if config is not None:
        import json
        (article_dir / "article.check.json").write_text(
            json.dumps(config, ensure_ascii=False), encoding="utf-8")
    for name, data in (files or {}).items():
        path = article_dir / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(data, str):
            path.write_text(data, encoding="utf-8")
        else:
            path.write_bytes(data)


def messages(issues):
    return [issue.message for issue in issues]


class CheckArticleTests(unittest.TestCase):
    def test_current_article_passes(self):
        issues, summaries = check_article.check_tree(ROOT)
        self.assertEqual([], messages(issues))
        self.assertEqual(1, len(summaries))

    def test_missing_image(self):
        text = "![alt](images/missing.png)\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertIn("image not found: images/missing.png",
                          messages(issues))

    def test_empty_alt(self):
        text = "![](images/one.png)\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, files={"images/one.png": PNG_1X1})
            issues, _ = check_article.check_tree(root)
            self.assertIn("image alt text is empty", messages(issues))

    def test_unclosed_fence(self):
        text = "```c\nint x = 1;\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertIn("unclosed code fence", messages(issues))

    def test_unclosed_comment(self):
        text = "<!-- comment\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertIn("unclosed HTML comment", messages(issues))

    def test_leak_in_code_fence(self):
        text = "```\nC:\\lab\\share\n```\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertIn("possible leak: absolute Windows path",
                          messages(issues))

    def test_leak_in_comment(self):
        text = "<!-- C:\\lab\\share -->\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertIn("possible leak: absolute Windows path",
                          messages(issues))

    def test_leak_credential(self):
        text = "```\npassword = \"x\"\n```\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertIn("possible leak: credential assignment",
                          messages(issues))

    def test_inline_code_image_is_not_a_link(self):
        text = "`![alt](images/missing.png)`\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertEqual([], messages(issues))

    def test_reference_style_is_rejected(self):
        text = "![alt][id]\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertTrue(any("reference-style" in item for item in
                                messages(issues)))

    def test_config_exact_size(self):
        text = "![alt](images/one.png)\n"
        config = {"image_sizes": {"images/one.png": {"width": 2, "height": 1}}}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config,
                          files={"images/one.png": PNG_1X1})
            issues, _ = check_article.check_tree(root)
            self.assertTrue(any("expected 2x1" in item for item in
                                messages(issues)))

    def test_config_width(self):
        text = "![alt](images/one.png)\n"
        config = {"image_width": 2}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config,
                          files={"images/one.png": PNG_1X1})
            issues, _ = check_article.check_tree(root)
            self.assertTrue(any("expected 2" in item for item in
                                messages(issues)))

    def test_config_unknown_key(self):
        text = "text\n"
        config = {"bogus": 1}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config)
            issues, _ = check_article.check_tree(root)
            self.assertTrue(any("unknown key" in item for item in
                                messages(issues)))

    def test_config_invalid_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            article_dir = root / "articles" / "test"
            article_dir.mkdir(parents=True)
            (article_dir / "article.md").write_text("text\n", encoding="utf-8")
            (article_dir / "article.check.json").write_text("{", encoding="utf-8")
            issues, _ = check_article.check_tree(root)
            self.assertTrue(any("invalid JSON" in item for item in
                                messages(issues)))

    def test_cover(self):
        text = "text\n"
        config = {"cover": {"path": "images/cover.png", "width": 1, "height": 1}}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config)
            issues, _ = check_article.check_tree(root)
            self.assertIn("cover not found: images/cover.png",
                          messages(issues))

    def test_required_file(self):
        text = "text\n"
        config = {"required_files": ["images/cover.png"]}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config)
            issues, _ = check_article.check_tree(root)
            self.assertIn("required file not found: images/cover.png",
                          messages(issues))

    def test_version(self):
        text = "text\n"
        config = {"version": "9.9.9"}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config)
            issues, _ = check_article.check_tree(root)
            self.assertIn("version 9.9.9 not found", messages(issues))

    def test_banned_term(self):
        text = "bad text\n"
        config = {"banned_terms": ["bad"]}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config)
            issues, _ = check_article.check_tree(root)
            self.assertIn("banned term: bad", messages(issues))

    def test_leak_allow(self):
        text = "```\nC:\\lab\\share\n```\n"
        config = {"leak_allow": ["C:\\lab\\share"]}
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, config=config)
            issues, _ = check_article.check_tree(root)
            self.assertEqual([], messages(issues))

    def test_missing_link(self):
        text = "[text](missing.md)\n"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text)
            issues, _ = check_article.check_tree(root)
            self.assertIn("link target not found: missing.md",
                          messages(issues))

    def test_html_image_alt(self):
        text = '<img src="images/one.png">\n'
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write_article(root, text, files={"images/one.png": PNG_1X1})
            issues, _ = check_article.check_tree(root)
            self.assertIn("HTML image alt text is empty", messages(issues))

    def test_directory_without_article(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "articles" / "empty").mkdir(parents=True)
            issues, _ = check_article.check_tree(root)
            self.assertIn("missing article.md", messages(issues))

    def test_invalid_utf8(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            article_dir = root / "articles" / "test"
            article_dir.mkdir(parents=True)
            (article_dir / "article.md").write_bytes(b"\xff")
            issues, _ = check_article.check_tree(root)
            self.assertTrue(any("cannot read UTF-8" in item for item in
                                messages(issues)))


if __name__ == "__main__":
    unittest.main()
