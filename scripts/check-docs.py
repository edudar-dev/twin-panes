#!/usr/bin/env python3
"""Fast documentation and archive-freeze guardrails for Twin Panes."""
from __future__ import annotations

import argparse
import bisect
import os
import pathlib
import re
import subprocess
import sys
import urllib.parse

SCHEME_RE = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")
FENCE_RE = re.compile(r"^(`{3,}|~{3,})(.*)$")
HEADING_RE = re.compile(r"^(#{1,6})\s+(.+?)\s*#*\s*$")
HTML_ANCHOR_RE = re.compile(r'<a\s+(?:[^>]*?\s+)?(?:id|name)=["\']([^"\']+)["\']', re.IGNORECASE)
INLINE_LINK_RE = re.compile(r"!?\[[^\]]*\]\(([^)\n]+)\)")
REF_LINK_RE = re.compile(r"^[ \t]*\[[^\]]+\]:[ \t]+(\S+)", re.MULTILINE)
LEGACY_URL_RE = re.compile(r"github\.com/edudar/twin-panes\b", re.IGNORECASE)
RETIRED_PLAN_REF_RE = re.compile(r"\bPLAN\.md\b", re.IGNORECASE)
RETIRED_PLAN_EXEMPT_PATHS = frozenset(
    {
        "scripts/check-docs.py",
        "scripts/test-check-docs.py",
    }
)
SPEC_AS_BUILT_RE = re.compile(r"\bAs built\b", re.IGNORECASE)
SPEC_TO_COME_RE = re.compile(r"\bTo come in M", re.IGNORECASE)
SPEC_TODO_RE = re.compile(r"\bTODO\b")
ISSUE_REF_RE = re.compile(r"(?:^|[\s(\[/])#\d+\b|https://github\.com/[^/\s]+/[^/\s]+/issues/\d+\b")

DECISION_HEADING_RE = re.compile(r"^#{2,6}\s+(?:\*\*)?(D\d+)\b")
DECISION_STATUS_LINE_RE = re.compile(
    r"^(?:[-*]\s+)?(?:\*\*|__|_)?Status(?:\s*:(?:\*\*|__|_)?|(?:\*\*|__|_)?\s*:)\s*(.+?)\s*(?:\*\*|__|_)?$",
    re.IGNORECASE,
)
DECISION_ID_CELL_RE = re.compile(r"^(?:\*\*)?(D\d+)(?:\*\*)?$")
STATUS_ACTIVE_RE = re.compile(r"^Active$")
STATUS_ACCEPTED_RE = re.compile(
    r"^Accepted\s*\(unimplemented\s*[—–-]\s*(?:\[#\d+\]\([^)]+\)|#\d+)[^)]*\)$"
)
STATUS_SUPERSEDED_RE = re.compile(
    r"^Superseded\s+by\s+(?:\[(D\d+)\]\([^)]+\)|(D\d+))(?:\s*[—–(-].*)?$"
)


def strip_inline_code(text: str) -> str:
    """Replace inline code spans (`...`) with spaces (preserving newlines) to avoid false positives."""
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        if text[i] == "`":
            ticks = 1
            while i + ticks < n and text[i + ticks] == "`":
                ticks += 1
            end = text.find("`" * ticks, i + ticks)
            if end != -1:
                span = text[i : end + ticks]
                out.append("".join("\n" if ch == "\n" else " " for ch in span))
                i = end + ticks
                continue
        out.append(text[i])
        i += 1
    return "".join(out)


def iter_prose_lines(text: str):
    """Yield (1-based line number, raw line outside fenced code blocks)."""
    fence_char: str | None = None
    fence_len = 0
    for lineno, line in enumerate(text.splitlines(), start=1):
        stripped = line.lstrip()
        match = FENCE_RE.match(stripped)
        if match:
            marker, info = match.group(1), match.group(2)
            if fence_char is None:
                # CommonMark forbids backticks in the info string of a backtick fence;
                # lines like ```foo``` are inline code spans, not fenced code blocks.
                if not (marker[0] == "`" and "`" in info):
                    fence_char = marker[0]
                    fence_len = len(marker)
                    continue
            elif marker[0] == fence_char and len(marker) >= fence_len and not info.strip():
                fence_char = None
                fence_len = 0
                continue
        if fence_char is None:
            yield lineno, line


def iter_prose_blocks(text: str):
    """Yield lists of (1-based line number, raw line) for contiguous non-blank prose blocks."""
    block: list[tuple[int, str]] = []
    for lineno, line in iter_prose_lines(text):
        if not line.strip():
            if block:
                yield block
                block = []
            continue
        if block and lineno != block[-1][0] + 1:
            yield block
            block = []
        block.append((lineno, line))
    if block:
        yield block


def github_heading_slug(raw_heading: str) -> str:
    """Convert a Markdown heading into a GitHub-compatible anchor slug."""
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", raw_heading)
    text = text.replace("`", "")
    text = text.strip().lower()
    text = re.sub(r"[^\w\s-]", "", text)
    return text.replace(" ", "-")


def extract_anchors(md_path: pathlib.Path) -> set[str]:
    """Return all GitHub-style heading slugs and HTML anchors in a Markdown file."""
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    text = md_path.read_text(encoding="utf-8")
    for _, line in iter_prose_lines(text):
        for html_id in HTML_ANCHOR_RE.findall(line):
            anchors.add(html_id)
        heading_match = HEADING_RE.match(line.strip())
        if heading_match:
            base = github_heading_slug(heading_match.group(2))
            if not base:
                continue
            seen = counts.get(base, 0)
            slug = base if seen == 0 else f"{base}-{seen}"
            counts[base] = seen + 1
            anchors.add(slug)
    return anchors


def parse_link_target(raw_target: str) -> str:
    """Extract URL/path portion from Markdown link target (stripping <> or title)."""
    target = raw_target.strip()
    if target.startswith("<"):
        end = target.find(">")
        if end != -1:
            return target[1:end].strip()
    parts = target.split()
    return parts[0] if parts else ""


def active_doc_files(root: pathlib.Path) -> list[pathlib.Path]:
    """Collect active documentation files present in the repository."""
    candidates = [
        root / "AGENTS.md",
        root / "README.md",
        root / "docs" / "DEVELOPMENT.md",
        root / "docs" / "SANDBOX-SPIKE.md",
        root / "docs" / "DECISIONS.md",
        root / "docs" / "archive" / "README.md",
    ]
    files = [path for path in candidates if path.is_file()]
    spec_dir = root / "docs" / "spec"
    if spec_dir.is_dir():
        files.extend(sorted(p for p in spec_dir.rglob("*.md") if p.is_file()))
    return files


def check_markdown_links(root: pathlib.Path, files: list[pathlib.Path]) -> list[str]:
    """Verify relative links and #heading anchors in active Markdown files."""
    errors: list[str] = []
    anchor_cache: dict[pathlib.Path, set[str]] = {}
    resolved_root = root.resolve()

    for doc_path in files:
        rel_doc = doc_path.relative_to(root)
        text = doc_path.read_text(encoding="utf-8")
        for block in iter_prose_blocks(text):
            block_text = "\n".join(line for _, line in block)
            line_starts: list[int] = []
            offset = 0
            for _, line in block:
                line_starts.append(offset)
                offset += len(line) + 1
            cleaned = strip_inline_code(block_text)

            targets: list[tuple[int, str]] = []
            for match in INLINE_LINK_RE.finditer(cleaned):
                idx = bisect.bisect_right(line_starts, match.start(1)) - 1
                targets.append((block[idx][0], parse_link_target(match.group(1))))
            for match in REF_LINK_RE.finditer(cleaned):
                idx = bisect.bisect_right(line_starts, match.start(1)) - 1
                targets.append((block[idx][0], parse_link_target(match.group(1))))
            targets.sort(key=lambda item: item[0])

            for lineno, target in targets:
                if not target or target.startswith("//") or SCHEME_RE.match(target):
                    continue
                if "#" in target:
                    path_part, anchor = target.split("#", 1)
                else:
                    path_part, anchor = target, ""

                path_part = urllib.parse.unquote(path_part)
                if path_part == "":
                    target_path = doc_path.resolve()
                else:
                    target_path = (doc_path.parent / path_part).resolve()

                try:
                    target_path.relative_to(resolved_root)
                except ValueError:
                    errors.append(f"{rel_doc}:{lineno}: link escapes repository root: {target}")
                    continue

                if not target_path.exists():
                    errors.append(f"{rel_doc}:{lineno}: broken link target '{target}'")
                    continue

                if anchor:
                    if target_path.is_dir() or target_path.suffix.lower() != ".md":
                        errors.append(
                            f"{rel_doc}:{lineno}: anchor '#{anchor}' requires a Markdown file target: {target}"
                        )
                        continue
                    anchors = anchor_cache.get(target_path)
                    if anchors is None:
                        anchors = extract_anchors(target_path)
                        anchor_cache[target_path] = anchors
                    if anchor not in anchors:
                        errors.append(
                            f"{rel_doc}:{lineno}: missing heading anchor '#{anchor}' in {target_path.relative_to(resolved_root)}"
                        )
    return errors


def check_retired_dirs(root: pathlib.Path) -> list[str]:
    """Ensure retired docs/PLAN.md and docs/plans/ or docs/reviews/ files do not exist."""
    errors: list[str] = []
    retired_plan = root / "docs" / "PLAN.md"
    if retired_plan.exists():
        errors.append("docs/PLAN.md: retired file must not exist outside docs/archive/")
    for rel in ("docs/plans", "docs/reviews"):
        retired = root / rel
        if retired.exists():
            leftovers = sorted(p.relative_to(root) for p in retired.rglob("*") if p.is_file())
            for item in leftovers:
                errors.append(f"{item}: file exists under retired directory {rel}/ (move to docs/archive/)")
    return errors


def _is_git_worktree_root(root: pathlib.Path) -> bool:
    """Return True when root itself is the top-level directory of a Git worktree."""
    top = _git(root, "rev-parse", "--show-toplevel")
    if top.returncode != 0 or not top.stdout.strip():
        return False
    return pathlib.Path(top.stdout.strip()).resolve() == root.resolve()


def _iter_repo_files(root: pathlib.Path) -> list[pathlib.Path]:
    """Return tracked and untracked non-ignored files in root (or walk non-git directories)."""
    if _is_git_worktree_root(root):
        listed = _git(
            root,
            "-c",
            "core.quotepath=false",
            "ls-files",
            "-z",
            "--cached",
            "--others",
            "--exclude-standard",
        )
        if listed.returncode == 0:
            files: list[pathlib.Path] = []
            for rel in listed.stdout.split("\0"):
                if not rel:
                    continue
                path = root / rel
                if path.is_file():
                    files.append(path)
            return sorted(files)

    skipped_dirs = {".git", ".build", ".claude", "build", "__pycache__"}
    files = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if d not in skipped_dirs)
        base = pathlib.Path(dirpath)
        for name in sorted(filenames):
            path = base / name
            if path.is_file():
                files.append(path)
    return files


def check_retired_plan_refs(root: pathlib.Path) -> list[str]:
    """Reject any PLAN.md reference outside docs/archive/ (exempting checker/test fixtures)."""
    errors: list[str] = []
    for path in _iter_repo_files(root):
        rel = path.relative_to(root).as_posix()
        if rel.startswith("docs/archive/") or rel in RETIRED_PLAN_EXEMPT_PATHS:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for lineno, line in enumerate(text.splitlines(), start=1):
            if RETIRED_PLAN_REF_RE.search(line):
                errors.append(
                    f"{rel}:{lineno}: retired 'PLAN.md' reference outside docs/archive/"
                )
    return errors


def _git(root: pathlib.Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(root), *args],
        capture_output=True,
        text=True,
        check=False,
    )


def _resolve_git_base(root: pathlib.Path, explicit_base: str | None) -> str | None:
    if explicit_base is not None:
        check = _git(root, "rev-parse", "--verify", f"{explicit_base}^{{commit}}")
        if check.returncode != 0:
            raise ValueError(f"invalid git base ref '{explicit_base}': {check.stderr.strip()}")
        return explicit_base

    if os.environ.get("GITHUB_EVENT_NAME") == "pull_request":
        p1 = _git(root, "rev-parse", "--verify", "HEAD^1^{commit}")
        p2 = _git(root, "rev-parse", "--verify", "HEAD^2^{commit}")
        if p1.returncode == 0 and p2.returncode == 0:
            return "HEAD^1"

    gh_base = os.environ.get("GITHUB_BASE_REF")
    if gh_base:
        remote_ref = f"origin/{gh_base}"
        if _git(root, "rev-parse", "--verify", f"{remote_ref}^{{commit}}").returncode == 0:
            mb = _git(root, "merge-base", remote_ref, "HEAD")
            if mb.returncode == 0:
                return mb.stdout.strip()

    if _git(root, "rev-parse", "--verify", "origin/main^{commit}").returncode == 0:
        mb = _git(root, "merge-base", "origin/main", "HEAD")
        if mb.returncode == 0:
            return mb.stdout.strip()

    if _git(root, "rev-parse", "--verify", "HEAD^{commit}").returncode == 0:
        return "HEAD"
    return None


def _is_frozen_archive_path(path: str) -> bool:
    return path.startswith("docs/archive/plans/") or path.startswith("docs/archive/reviews/")


def _is_retired_source_path(path: str) -> bool:
    return path.startswith("docs/plans/") or path.startswith("docs/reviews/")


def check_frozen_archive(
    root: pathlib.Path,
    base: str | None = None,
    allow_archive_edits: bool = False,
) -> list[str]:
    """Ensure frozen docs/archive/{plans,reviews}/ files are not edited or added."""
    if allow_archive_edits:
        return []
    if not _is_git_worktree_root(root):
        return []

    errors: list[str] = []
    try:
        resolved_base = _resolve_git_base(root, base)
    except ValueError as exc:
        return [str(exc)]

    if resolved_base is not None:
        diff = _git(root, "-c", "core.quotepath=false", "diff", "--name-status", "-z", "-M100%", resolved_base, "--")
        if diff.returncode != 0:
            return [f"git diff failed: {diff.stderr.strip()}"]
        tokens = diff.stdout.rstrip("\0").split("\0") if diff.stdout else []
        idx = 0
        while idx < len(tokens):
            status = tokens[idx]
            if status.startswith(("R", "C")) and idx + 2 < len(tokens):
                old_path, new_path = tokens[idx + 1], tokens[idx + 2]
                idx += 3
                if status == "R100" and _is_retired_source_path(old_path) and _is_frozen_archive_path(new_path):
                    continue
                if _is_frozen_archive_path(old_path) or _is_frozen_archive_path(new_path):
                    errors.append(
                        f"{new_path}: unauthorized archive change ({status} from {old_path})"
                    )
            elif idx + 1 < len(tokens):
                path = tokens[idx + 1]
                idx += 2
                if _is_frozen_archive_path(path):
                    errors.append(f"{path}: unauthorized modification to frozen archive ({status})")
            else:
                break

    untracked = _git(
        root,
        "-c",
        "core.quotepath=false",
        "ls-files",
        "-z",
        "--others",
        "--exclude-standard",
        "--",
        "docs/archive/plans",
        "docs/archive/reviews",
    )
    if untracked.returncode == 0:
        for path in untracked.stdout.split("\0"):
            if path:
                errors.append(f"{path}: untracked file in frozen archive")

    return errors


def check_legacy_urls(root: pathlib.Path, active_files: list[pathlib.Path]) -> list[str]:
    """Reject legacy github.com/edudar/twin-panes URLs in active docs and templates."""
    errors: list[str] = []
    extra = [
        p
        for p in [
            root / ".github" / "PULL_REQUEST_TEMPLATE.md",
            *(
                sorted((root / ".github" / "ISSUE_TEMPLATE").glob("*.yml"))
                if (root / ".github" / "ISSUE_TEMPLATE").is_dir()
                else []
            ),
        ]
        if p.is_file()
    ]
    for path in [*active_files, *extra]:
        rel = path.relative_to(root)
        text = path.read_text(encoding="utf-8")
        for lineno, line in enumerate(text.splitlines(), start=1):
            if LEGACY_URL_RE.search(line):
                errors.append(
                    f"{rel}:{lineno}: legacy 'github.com/edudar/twin-panes' URL; use 'edudar-dev/twin-panes'"
                )
    return errors


def check_spec_drift_markers(root: pathlib.Path) -> list[str]:
    """Reject temporal drift markers inside docs/spec/ when present."""
    spec_dir = root / "docs" / "spec"
    if not spec_dir.is_dir():
        return []
    errors: list[str] = []
    for path in sorted(p for p in spec_dir.rglob("*.md") if p.is_file()):
        rel = path.relative_to(root)
        text = path.read_text(encoding="utf-8")
        for lineno, line in iter_prose_lines(text):
            cleaned = strip_inline_code(line)
            if SPEC_AS_BUILT_RE.search(cleaned):
                errors.append(f"{rel}:{lineno}: banned temporal marker 'As built' in docs/spec/")
            if SPEC_TO_COME_RE.search(cleaned):
                errors.append(f"{rel}:{lineno}: banned temporal marker 'To come in M...' in docs/spec/")
            if SPEC_TODO_RE.search(cleaned) and not ISSUE_REF_RE.search(cleaned):
                errors.append(f"{rel}:{lineno}: unlinked TODO in docs/spec/ (link #<issue>)")
    return errors


def _parse_decisions_from_headings(text: str) -> list[tuple[str, int, str | None]]:
    entries: list[tuple[str, int, str | None]] = []
    current_id: str | None = None
    current_line = 0
    current_status: str | None = None

    for lineno, line in iter_prose_lines(text):
        heading = DECISION_HEADING_RE.match(line.strip())
        if heading:
            if current_id is not None:
                entries.append((current_id, current_line, current_status))
            current_id = heading.group(1)
            current_line = lineno
            current_status = None
            continue
        if current_id is not None and current_status is None:
            status_match = DECISION_STATUS_LINE_RE.match(line.strip())
            if status_match:
                current_status = status_match.group(1).strip()

    if current_id is not None:
        entries.append((current_id, current_line, current_status))
    return entries


def _split_markdown_row(line: str) -> list[str]:
    stripped = line.strip()
    cells: list[str] = []
    current: list[str] = []
    i = 0
    n = len(stripped)
    ended_with_pipe = False
    while i < n:
        ch = stripped[i]
        if ch == "\\" and i + 1 < n and stripped[i + 1] in ("|", "\\"):
            current.append("|" if stripped[i + 1] == "|" else "\\\\")
            ended_with_pipe = False
            i += 2
            continue
        if ch == "|":
            cells.append("".join(current).strip())
            current = []
            ended_with_pipe = True
            i += 1
            continue
        current.append(ch)
        ended_with_pipe = False
        i += 1
    cells.append("".join(current).strip())
    if stripped.startswith("|") and cells:
        cells = cells[1:]
    if ended_with_pipe and cells:
        cells = cells[:-1]
    return cells


def _parse_decisions_from_tables(text: str) -> list[tuple[str, int, str | None]]:
    entries: list[tuple[str, int, str | None]] = []
    lines = list(iter_prose_lines(text))
    i = 0
    while i < len(lines):
        lineno, line = lines[i]
        if "|" in line and i + 1 < len(lines) and re.match(r"^\s*\|?[\s:-]+\|", lines[i + 1][1]):
            headers = [h.lower() for h in _split_markdown_row(line)]
            if "status" in headers:
                status_idx = headers.index("status")
                i += 2
                while i < len(lines) and "|" in lines[i][1] and lines[i][1].strip():
                    row_lineno, row_line = lines[i]
                    cells = _split_markdown_row(row_line)
                    if cells:
                        id_match = DECISION_ID_CELL_RE.match(cells[0])
                        if id_match:
                            status_val = cells[status_idx] if status_idx < len(cells) else None
                            entries.append((id_match.group(1), row_lineno, status_val or None))
                    i += 1
                continue
        i += 1
    return entries


def check_decisions(root: pathlib.Path) -> list[str]:
    """Validate docs/DECISIONS.md IDs, Status values, and Superseded-by targets."""
    decisions_path = root / "docs" / "DECISIONS.md"
    if not decisions_path.is_file():
        return []

    rel = decisions_path.relative_to(root)
    text = decisions_path.read_text(encoding="utf-8")
    entries = _parse_decisions_from_headings(text)
    if not entries:
        entries = _parse_decisions_from_tables(text)

    if not entries:
        return [f"{rel}:1: no decision entries (D<n>) found"]

    errors: list[str] = []
    seen_ids: dict[str, int] = {}
    for dec_id, lineno, _ in entries:
        if dec_id in seen_ids:
            errors.append(
                f"{rel}:{lineno}: duplicate decision ID {dec_id} (first defined at line {seen_ids[dec_id]})"
            )
        else:
            seen_ids[dec_id] = lineno

    defined_ids = set(seen_ids)
    for dec_id, lineno, status in entries:
        if not status:
            errors.append(f"{rel}:{lineno}: decision {dec_id} is missing a Status value")
            continue
        normalized_status = status.strip("`").strip()
        if STATUS_ACTIVE_RE.match(normalized_status) or STATUS_ACCEPTED_RE.match(normalized_status):
            continue
        superseded_match = STATUS_SUPERSEDED_RE.match(normalized_status)
        if not superseded_match:
            errors.append(
                f"{rel}:{lineno}: decision {dec_id} has invalid Status '{status}' "
                "(expected Active, Accepted (unimplemented — #N), or Superseded by Dxx)"
            )
            continue
        target_id = superseded_match.group(1) or superseded_match.group(2)
        if target_id == dec_id:
            errors.append(f"{rel}:{lineno}: decision {dec_id} cannot supersede itself")
        elif target_id not in defined_ids:
            errors.append(
                f"{rel}:{lineno}: decision {dec_id} references unknown target '{target_id}'"
            )
    return errors


def run_checks(
    root: pathlib.Path,
    base: str | None = None,
    allow_archive_edits: bool = False,
) -> list[str]:
    """Run all documentation checks against root and return error strings."""
    active_files = active_doc_files(root)
    errors: list[str] = []
    errors.extend(check_retired_dirs(root))
    errors.extend(check_retired_plan_refs(root))
    errors.extend(check_frozen_archive(root, base=base, allow_archive_edits=allow_archive_edits))
    errors.extend(check_markdown_links(root, active_files))
    errors.extend(check_legacy_urls(root, active_files))
    errors.extend(check_spec_drift_markers(root))
    errors.extend(check_decisions(root))
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Validate Twin Panes documentation and archive rules.")
    parser.add_argument(
        "--root",
        type=pathlib.Path,
        default=pathlib.Path(__file__).resolve().parent.parent,
        help="Repository root directory.",
    )
    parser.add_argument(
        "--base",
        default=None,
        help="Git ref to diff frozen docs/archive/ against.",
    )
    parser.add_argument(
        "--allow-archive-edits",
        action="store_true",
        help="Allow edits under frozen docs/archive/{plans,reviews}/.",
    )
    args = parser.parse_args(argv)
    root = args.root.resolve()
    errors = run_checks(root, base=args.base, allow_archive_edits=args.allow_archive_edits)
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        print(f"Docs check failed with {len(errors)} error(s).", file=sys.stderr)
        return 1
    checked_count = len(active_doc_files(root))
    print(f"Docs check passed ({checked_count} active doc file(s) checked).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
