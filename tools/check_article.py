#!/usr/bin/env python3
"""Check article sources in articles/*/article.md.

Structural checks run for every article:
  - UTF-8 decoding;
  - local links and images exist;
  - Markdown images have non-empty alt text;
  - fenced code blocks and HTML comments are closed;
  - reference-style links/images are rejected (use inline links).

Editorial policy runs only when articles/<slug>/article.check.json exists:
  - version string is present;
  - image width or exact image size;
  - cover size;
  - banned terms;
  - required files.

A leak scan runs over every raw line, including fenced code and comments.

Usage: python3 -I tools/check_article.py [--article SLUG] [--root DIR]
Exit code 0 when all checks pass, 1 otherwise.
"""

import argparse
import json
import re
import struct
import sys
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent

FENCE_RE = re.compile(r"^(\s{0,3})(`{3,}|~{3,})(.*)$")
IMAGE_RE = re.compile(
    r"!\[([^\]]*)\]\(\s*(<[^>]*>|[^)\s]+)"
    r"(?:\s+(\"[^\"]*\"|'[^']*'))?\s*\)"
)
LINK_RE = re.compile(
    r"(?<!!)\[([^\]]*)\]\(\s*(<[^>]*>|[^)\s]+)"
    r"(?:\s+(\"[^\"]*\"|'[^']*'))?\s*\)"
)
HTML_IMG_RE = re.compile(r"<img\b[^>]*>", re.IGNORECASE)
HTML_A_RE = re.compile(r"<a\b[^>]*>", re.IGNORECASE)
ATTR_RE = re.compile(
    r"(?<![\w-])(src|href|alt)\s*=\s*(\"([^\"]*)\"|'([^']*)')",
    re.IGNORECASE | re.DOTALL,
)
REF_IMAGE_RE = re.compile(r"!\[[^\]]*\]\[[^\]]*\]")
REF_LINK_RE = re.compile(r"(?<!!)\[[^\]]*\]\[[^\]]*\]")

LEAK_PATTERNS: Sequence[Tuple[re.Pattern, str]] = (
    (re.compile(r"(?i)\b[A-Z]:[\\/](?!article\b)[^\s\"'<>|]+"),
     "absolute Windows path"),
    (re.compile(r"(?i)\\\\[A-Za-z0-9._-]+\\"), "UNC path"),
    (re.compile(r"(?i)\b(?:password|passwd|token|secret)\s*[:=]"),
     "credential assignment"),
    (re.compile(r"(?i)%TEMP%"), "local temp variable"),
)

ALLOWED_CONFIG_KEYS = {
    "version",
    "image_width",
    "image_sizes",
    "cover",
    "banned_terms",
    "required_files",
    "leak_allow",
}


class Issue:
    def __init__(self, path: Path, line: Optional[int], message: str):
        self.path = path
        self.line = line
        self.message = message


class Summary:
    def __init__(self, path: Path, images: int, fences: int, policy: bool):
        self.path = path
        self.images = images
        self.fences = fences
        self.policy = policy


class Parser(argparse.ArgumentParser):
    def error(self, message):
        self.print_usage(sys.stderr)
        print("%s: error: %s" % (self.prog, message), file=sys.stderr)
        raise SystemExit(1)


def relative(path: Path, root: Path) -> str:
    try:
        return path.resolve().relative_to(root.resolve()).as_posix()
    except ValueError:
        return path.as_posix()


def normalize_rel(value: str) -> str:
    value = value.replace("\\", "/").strip()
    while value.startswith("./"):
        value = value[2:]
    return value


def mask_comments(line: str, in_comment: bool) -> Tuple[str, bool, Optional[str]]:
    """Mask comments and inline code while preserving character positions."""
    out = list(line)
    i = 0
    while i < len(line):
        if in_comment:
            end = line.find("-->", i)
            if end < 0:
                for j in range(i, len(line)):
                    out[j] = " "
                return "".join(out), True, None
            for j in range(i, end + 3):
                out[j] = " "
            i = end + 3
            in_comment = False
            continue
        if line.startswith("<!--", i):
            in_comment = True
            continue
        if line[i] == "`":
            run = 1
            while i + run < len(line) and line[i + run] == "`":
                run += 1
            end = line.find("`" * run, i + run)
            if end < 0:
                for j in range(i, len(line)):
                    out[j] = " "
                return "".join(out), False, None
            for j in range(i, end + run):
                out[j] = " "
            i = end + run
            continue
        i += 1
    return "".join(out), in_comment, None


def mask_source(lines: Sequence[str]) -> Tuple[List[str], List[Issue], List[Issue]]:
    """Return visible lines, fence/comment issues, and code fence line numbers."""
    visible: List[str] = []
    issues: List[Issue] = []
    fences: List[Issue] = []
    in_fence = False
    fence_char = ""
    fence_len = 0
    fence_line = 0
    in_comment = False
    comment_line = 0

    for number, line in enumerate(lines, 1):
        if in_fence:
            visible.append(" " * len(line))
            match = FENCE_RE.match(line)
            if (match and match.group(2)[0] == fence_char
                    and len(match.group(2)) >= fence_len):
                in_fence = False
            continue

        if in_comment:
            masked, in_comment, _ = mask_comments(line, in_comment)
            if not in_comment:
                comment_line = 0
            visible.append(masked)
            continue

        match = FENCE_RE.match(line)
        if match:
            in_fence = True
            fence_char = match.group(2)[0]
            fence_len = len(match.group(2))
            fence_line = number
            fences.append(Issue(Path(), number, "code fence"))
            visible.append(" " * len(line))
            continue

        masked, in_comment, _ = mask_comments(line, in_comment)
        if in_comment:
            if not comment_line:
                comment_line = number
        elif comment_line:
            comment_line = 0
        visible.append(masked)

    if in_fence:
        issues.append(Issue(Path(), fence_line, "unclosed code fence"))
    if in_comment:
        issues.append(Issue(Path(), comment_line or len(lines),
                            "unclosed HTML comment"))
    return visible, issues, fences


def image_size(path: Path) -> Tuple[int, int, str]:
    data = path.read_bytes()
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        if len(data) < 24:
            raise ValueError("truncated PNG")
        width, height = struct.unpack(">II", data[16:24])
        return width, height, "png"
    if data[:6] in (b"GIF87a", b"GIF89a"):
        if len(data) < 10:
            raise ValueError("truncated GIF")
        width, height = struct.unpack("<HH", data[6:10])
        return width, height, "gif"
    if data.startswith(b"\xff\xd8"):
        sof = {
            0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7,
            0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF,
        }
        i = 2
        while i + 4 <= len(data):
            if data[i] != 0xFF:
                i += 1
                continue
            while i < len(data) and data[i] == 0xFF:
                i += 1
            if i >= len(data):
                break
            marker = data[i]
            i += 1
            if marker in (0xD8, 0xD9):
                continue
            if marker == 0xDA:
                break
            if i + 2 > len(data):
                break
            length = struct.unpack(">H", data[i:i + 2])[0]
            if length < 2:
                break
            if marker in sof and i + 7 <= len(data):
                height, width = struct.unpack(">HH", data[i + 3:i + 7])
                return width, height, "jpeg"
            i += length
        raise ValueError("JPEG size marker not found")
    raise ValueError("unsupported image format (expected PNG, JPEG, or GIF)")


def local_target(raw: str) -> Optional[str]:
    target = raw.strip()
    if target.startswith("<") and target.endswith(">"):
        target = target[1:-1].strip()
    if not target:
        return None
    lowered = target.lower()
    if lowered.startswith(("#", "http://", "https://", "mailto:", "tel:",
                           "data:", "ftp:", "//")):
        return None
    target = target.split("#", 1)[0]
    if not target:
        return None
    target = unquote(target)
    if target.startswith("/"):
        return None
    return target


def html_attr(tag: str, name: str) -> Optional[str]:
    for match in ATTR_RE.finditer(tag):
        if match.group(1).lower() == name:
            return match.group(3) if match.group(3) is not None else match.group(4)
    return None


def load_config(path: Path, issues: List[Issue]) -> Optional[Dict]:
    if not path.is_file():
        return None
    try:
        with path.open(encoding="utf-8") as handle:
            config = json.load(handle)
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        issues.append(Issue(path, None, "invalid JSON: %s" % exc))
        return None
    if not isinstance(config, dict):
        issues.append(Issue(path, None, "config must be a JSON object"))
        return None

    def problem(message):
        issues.append(Issue(path, None, message))

    unknown = sorted(set(config) - ALLOWED_CONFIG_KEYS)
    if unknown:
        problem("unknown key(s): %s" % ", ".join(unknown))
    if "version" in config and (
            not isinstance(config["version"], str) or not config["version"]):
        problem("version must be a non-empty string")
    if "image_width" in config and (
            not isinstance(config["image_width"], int)
            or isinstance(config["image_width"], bool)
            or config["image_width"] <= 0):
        problem("image_width must be a positive integer")
    if "image_sizes" in config:
        sizes = config["image_sizes"]
        if not isinstance(sizes, dict):
            problem("image_sizes must be an object")
        else:
            for key, value in sizes.items():
                if not isinstance(key, str) or not key:
                    problem("image_sizes keys must be non-empty strings")
                    continue
                if not isinstance(value, dict) or set(value) != {"width", "height"}:
                    problem("image_sizes[%r] must contain width and height" % key)
                    continue
                for field in ("width", "height"):
                    if (not isinstance(value[field], int)
                            or isinstance(value[field], bool)
                            or value[field] <= 0):
                        problem("image_sizes[%r].%s must be a positive integer"
                                % (key, field))
    if "cover" in config:
        cover = config["cover"]
        if not isinstance(cover, dict) or set(cover) != {"path", "width", "height"}:
            problem("cover must contain path, width, and height")
        else:
            if not isinstance(cover["path"], str) or not cover["path"]:
                problem("cover.path must be a non-empty string")
            for field in ("width", "height"):
                if (not isinstance(cover[field], int)
                        or isinstance(cover[field], bool)
                        or cover[field] <= 0):
                    problem("cover.%s must be a positive integer" % field)
    for field in ("banned_terms", "required_files", "leak_allow"):
        if field in config:
            value = config[field]
            if not isinstance(value, list) or any(
                    not isinstance(item, str) or not item for item in value):
                problem("%s must be an array of non-empty strings" % field)
    return config if not any(i.path == path for i in issues) else None


def check_article(path: Path, root: Path) -> Tuple[List[Issue], Summary]:
    issues: List[Issue] = []
    try:
        text = path.read_bytes().decode("utf-8-sig")
    except (OSError, UnicodeDecodeError) as exc:
        return (
            [Issue(path, None, "cannot read UTF-8: %s" % exc)],
            Summary(path, 0, 0, False),
        )

    lines = text.splitlines()
    visible, mask_issues, fences = mask_source(lines)
    for issue in mask_issues:
        issue.path = path
    issues.extend(mask_issues)

    config = load_config(path.parent / "article.check.json", issues)
    images: List[Tuple[str, Path, int]] = []

    for number, line in enumerate(visible, 1):
        if REF_IMAGE_RE.search(line) or REF_LINK_RE.search(line):
            issues.append(Issue(path, number,
                               "reference-style links are not supported; use inline"))

        for match in IMAGE_RE.finditer(line):
            alt = match.group(1).strip()
            if not alt:
                issues.append(Issue(path, number, "image alt text is empty"))
            target = local_target(match.group(2))
            if target is None:
                continue
            image_path = (path.parent / target).resolve()
            rel = normalize_rel(target)
            if not image_path.is_file():
                issues.append(Issue(path, number,
                                   "image not found: %s" % target))
                continue
            images.append((rel, image_path, number))

        for match in LINK_RE.finditer(line):
            target = local_target(match.group(2))
            if target is None:
                continue
            if not (path.parent / target).exists():
                issues.append(Issue(path, number,
                                   "link target not found: %s" % target))

        for tag in HTML_IMG_RE.finditer(line):
            src = html_attr(tag.group(0), "src")
            if not src:
                continue
            alt = html_attr(tag.group(0), "alt")
            if alt is None or not alt.strip():
                issues.append(Issue(path, number,
                                   "HTML image alt text is empty"))
            target = local_target(src)
            if target is None:
                continue
            image_path = (path.parent / target).resolve()
            rel = normalize_rel(target)
            if not image_path.is_file():
                issues.append(Issue(path, number,
                                   "image not found: %s" % target))
                continue
            images.append((rel, image_path, number))

        for tag in HTML_A_RE.finditer(line):
            href = html_attr(tag.group(0), "href")
            if not href:
                continue
            target = local_target(href)
            if target is not None and not (path.parent / target).exists():
                issues.append(Issue(path, number,
                                   "link target not found: %s" % target))

    if config:
        sizes = config.get("image_sizes", {})
        default_width = config.get("image_width")
        for rel, image_path, number in images:
            try:
                width, height, _ = image_size(image_path)
            except (OSError, ValueError) as exc:
                issues.append(Issue(path, number,
                                   "cannot read image size for %s: %s"
                                   % (rel, exc)))
                continue
            expected = sizes.get(rel)
            if expected:
                if (width, height) != (expected["width"], expected["height"]):
                    issues.append(Issue(
                        path, number,
                        "image %s is %dx%d, expected %dx%d"
                        % (rel, width, height,
                           expected["width"], expected["height"])))
            elif default_width and width != default_width:
                issues.append(Issue(
                    path, number,
                    "image %s is %d px wide, expected %d"
                    % (rel, width, default_width)))

        cover = config.get("cover")
        if cover:
            cover_rel = normalize_rel(cover["path"])
            cover_file = (path.parent / cover_rel).resolve()
            if not cover_file.is_file():
                issues.append(Issue(path, None,
                                   "cover not found: %s" % cover["path"]))
            else:
                try:
                    width, height, _ = image_size(cover_file)
                    if (width, height) != (cover["width"], cover["height"]):
                        issues.append(Issue(
                            path, None,
                            "cover is %dx%d, expected %dx%d"
                            % (width, height, cover["width"], cover["height"])))
                except (OSError, ValueError) as exc:
                    issues.append(Issue(path, None,
                                       "cannot read cover size: %s" % exc))

        version = config.get("version")
        if version and not any(version in line for line in visible):
            issues.append(Issue(path, None,
                               "version %s not found" % version))

        for term in config.get("banned_terms", []):
            for number, line in enumerate(visible, 1):
                if term in line:
                    issues.append(Issue(path, number,
                                       "banned term: %s" % term))

        for required in config.get("required_files", []):
            target = normalize_rel(required)
            if not (path.parent / target).is_file():
                issues.append(Issue(path, None,
                                   "required file not found: %s" % required))

    allow = set(config.get("leak_allow", [])) if config else set()
    for number, line in enumerate(lines, 1):
        if any(item in line for item in allow):
            continue
        for pattern, label in LEAK_PATTERNS:
            if pattern.search(line):
                issues.append(Issue(path, number,
                                   "possible leak: %s" % label))

    return issues, Summary(path, len(images), len(fences), bool(config))


def check_tree(root: Path, article_filter: Optional[str] = None
               ) -> Tuple[List[Issue], List[Summary]]:
    issues: List[Issue] = []
    summaries: List[Summary] = []
    articles_dir = root / "articles"
    if not articles_dir.is_dir():
        return [Issue(articles_dir, None, "articles directory not found")], []

    found = False
    for article_dir in sorted(p for p in articles_dir.iterdir()
                              if p.is_dir() and not p.name.startswith(".")):
        article = article_dir / "article.md"
        if not article.is_file():
            issues.append(Issue(article, None, "missing article.md"))
            continue
        if article_filter and article_dir.name != article_filter:
            continue
        found = True
        article_issues, summary = check_article(article, root)
        issues.extend(article_issues)
        summaries.append(summary)

    if article_filter and not found:
        issues.append(Issue(articles_dir / article_filter, None,
                           "article not found: %s" % article_filter))
    if not summaries and not issues:
        issues.append(Issue(articles_dir, None, "no articles found"))
    return issues, summaries


def main() -> int:
    parser = Parser(description="Check article sources.")
    parser.add_argument("--article", help="check only this articles/<slug>")
    parser.add_argument("--root", type=Path, default=ROOT,
                        help="repository root (default: script parent)")
    args = parser.parse_args()
    root = args.root.resolve()
    if not root.is_dir():
        parser.error("root is not a directory: %s" % root)

    issues, summaries = check_tree(root, args.article)
    for issue in issues:
        location = relative(issue.path, root)
        if issue.line is not None:
            location = "%s:%d" % (location, issue.line)
        print("%s: %s" % (location, issue.message), file=sys.stderr)

    for summary in summaries:
        print("article: %s: OK (%d images, %d code blocks%s)"
              % (relative(summary.path, root), summary.images, summary.fences,
                 ", policy" if summary.policy else ", structural/leak only"))

    if issues:
        print("article: %d problem(s)" % len(issues), file=sys.stderr)
        return 1
    print("article: %d article(s) OK" % len(summaries))
    return 0


if __name__ == "__main__":
    sys.exit(main())
