#!/usr/bin/env python3
"""
repomix-gemini.py — One-command, Gemini-browser-optimized Repomix packer for any repository.

Default behavior (no flags):
  - Packs FULL, UNCOMPRESSED production source + root docs/manifests with line numbers.
  - Targets 1–4 coarse XML packs (--max-kb 1500) to fit Gemini web's 10-file/prompt cap
    while leaving attachment slots for runtime telemetry (footprint, heap -s, logs).
  - Excludes tests (including Xcode *Tests/*UITests targets), binaries, lockfiles, certs,
    ML models, asset catalogs, fixtures, logs, and oversized data files (> --max-file-kb).
  - Strips Repomix's repeated <file_summary> boilerplate (--no-file-summary) and drops
    empty chunks caused by repo .ignore/.repomixignore rules.
  - Reports actual file counts and token totals, warning if packs exceed 8 files or ~650k tokens.

Optional flags:
  --include-tests     Also pack tests into separate <prefix>-tests*.xml file(s).
  --tests-only        Pack only test files.
  --compress          Use Tree-sitter skeleton compression (Stage 1 for >650k-token repos).
  --remove-comments   Strip code comments to shrink token count.
  --no-docs           Exclude docs/ and Markdown files (except root governance/manifests).
  --keep-summary      Keep Repomix's <file_summary> header in each pack.
  --max-kb N          Hard size ceiling per XML file in KB (default: 1500).
  --max-file-kb N     Skip individual files larger than N KB (default: 400; 0 disables).
"""

from __future__ import annotations

import argparse
import fnmatch
import os
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

DEFAULT_MAX_KB = 1500
DEFAULT_MAX_FILE_KB = 400
GEMINI_SAFE_PACK_LIMIT = 8
GEMINI_SAFE_TOKEN_LIMIT = 650_000

DEFAULT_IGNORE_PATTERNS = [
    # VCS / build / vendor / IDE / temp directories
    ".git/*", "node_modules/*", "vendor/*", "Pods/*", "Carthage/*",
    "dist/*", "build/*", ".build/*", "DerivedData/*", "target/*",
    "__pycache__/*", ".venv/*", "venv/*", ".next/*", ".nuxt/*", "out/*", "tmp/*",
    ".swiftpm/*", ".pytest_cache/*", ".serena/*", "_site/*",
    "*.xcresult/*", "xcuserdata/*", "*.xcuserstate", "*.dSYM/*",
    # Asset catalogs, marketing sites, appstore metadata, CI/packaging noise
    "*.xcassets/*", "screenshots/*", "site/*", "landing/*", "appstore/*",
    "fastlane/*", "demo-feeds/*", "buildscripts/*", "LICENSES/*",
    "LICENSE", "LICENSE.*", "CODE_OF_CONDUCT.md", "CONTRIBUTING.md", "THIRD-PARTY-NOTICES.md",
    "repomix-gemini.py", "*repomix*.xml", "*dump*.xml", "testresults.txt", "*.log",
    # Lockfiles & resolved manifests
    "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb",
    "Cargo.lock", "Podfile.lock", "Package.resolved", "Gemfile.lock",
    "poetry.lock", "composer.lock", "go.sum", "flake.lock",
    # Certs, keys, provisioning, encrypted blobs
    "*.enc", "*.p12", "*.cer", "*.crt", "*.pem", "*.key",
    "*.mobileprovision", "*.provisionprofile", "*.keystore", "*.jks",
    # Binary / media / fonts / archives / databases / ML weights
    "*.png", "*.jpg", "*.jpeg", "*.gif", "*.webp", "*.bmp", "*.ico", "*.icns",
    "*.svg", "*.avif", "*.heic", "*.tif", "*.tiff", "*.car",
    "*.pdf", "*.zip", "*.tar", "*.gz", "*.tgz", "*.bz2", "*.xz", "*.7z", "*.rar",
    "*.woff", "*.woff2", "*.ttf", "*.otf", "*.eot",
    "*.mp3", "*.mp4", "*.mov", "*.wav", "*.avi", "*.mkv",
    "*.sqlite", "*.sqlite3", "*.db", "*.db-wal", "*.db-shm", "*.realm",
    "*.bin", "*.dat", "*.dylib", "*.so", "*.a", "*.o",
    "*.mlpackage/*", "*.mlmodelc/*", "*.mlmodel", "*.safetensors", "*.onnx", "*.gguf", "*.pt", "*.pth",
    # Minified / sourcemaps / snapshots / heavy fixtures / mockups
    "*.min.js", "*.min.css", "*.bundle.js", "*.map", "*.snap",
    "**/Fixtures/*", "**/fixtures/*", "**/__snapshots__/*", "**/mockups/*",
    "*fixture*.sql", "*fixture*.json", "*golden*.json",
]

COMPRESSIBLE_CODE_EXTS = {
    ".swift", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs",
    ".py", ".rs", ".go", ".java", ".kt", ".kts", ".c", ".h",
    ".cc", ".cpp", ".cxx", ".hpp", ".m", ".mm", ".cs", ".rb",
    ".php", ".scala", ".dart", ".zig", ".lua", ".sh", ".bash",
}

ROOT_PRIORITY_FILES = {
    "CLAUDE.md", "AGENTS.md", "README.md", "ARCHITECTURE.md", "INDEX.md",
    "project.yml", "Package.swift", "package.json", "Cargo.toml",
    "pyproject.toml", "go.mod", "Makefile", "CMakeLists.txt",
}

TEST_DIR_EXACT = {"tests", "test", "__tests__", "spec", "specs", "uitests"}
TEST_DIR_PASCAL_SUFFIXES = ("Tests", "UITests", "Test", "Specs", "Spec")
TEST_DIR_DELIM_SUFFIXES = ("_tests", "-tests", "_test", "-test", "_specs", "-specs", "_spec", "-spec")
TEST_FILE_PASCAL_SUFFIXES = ("Tests", "UITests", "TestCase", "Specs", "Spec")
TEST_FILE_SUFFIXES = (
    "_test.go", "_test.py", "_test.rs", "_test.swift", "_tests.swift",
    ".test.js", ".test.ts", ".test.tsx", ".test.jsx",
    ".spec.js", ".spec.ts", ".spec.tsx", ".spec.jsx",
)

FILE_TAG_RE = re.compile(r'^<file path="', re.MULTILINE)
TOKEN_COUNT_RE = re.compile(r"Total Tokens:\s*([\d,]+)")


@dataclass
class PackResult:
    path: Path
    size_bytes: int
    file_count: int
    tokens: int
    first_file: str
    last_file: str


def is_probably_binary(path: Path) -> bool:
    try:
        with path.open("rb") as f:
            chunk = f.read(4096)
        return b"\x00" in chunk
    except OSError:
        return True


def is_test_path(rel_path: str) -> bool:
    parts = rel_path.split("/")
    dirs, filename = parts[:-1], parts[-1]

    for d in dirs:
        dl = d.lower()
        if dl in TEST_DIR_EXACT or d.endswith(TEST_DIR_PASCAL_SUFFIXES) or dl.endswith(TEST_DIR_DELIM_SUFFIXES):
            return True

    fl = filename.lower()
    stem = Path(filename).stem
    if (
        fl.startswith("test_")
        or fl.endswith(TEST_FILE_SUFFIXES)
        or stem.endswith(TEST_FILE_PASCAL_SUFFIXES)
    ):
        return True

    return False


def normalize_pattern(pat: str, repo_root: Path) -> str:
    cleaned = pat.strip()
    if cleaned.startswith("./"):
        cleaned = cleaned[2:]
    if cleaned.endswith("/**"):
        cleaned = cleaned[:-3] + "/*"
    elif cleaned.endswith("/"):
        cleaned = cleaned + "*"
    elif not any(ch in cleaned for ch in "*?[") and (repo_root / cleaned).is_dir():
        cleaned = f"{cleaned}/*"
    return cleaned


def matches_any(rel_path: str, patterns: Iterable[str]) -> bool:
    name = os.path.basename(rel_path)
    for pat in patterns:
        if not pat:
            continue
        if fnmatch.fnmatch(rel_path, pat) or fnmatch.fnmatch(name, pat):
            return True
        if pat.startswith("**/") and fnmatch.fnmatch(rel_path, pat[3:]):
            return True
        if pat.endswith("/*") and not pat.startswith("*"):
            prefix = pat[:-1]
            if rel_path.startswith(prefix) or f"/{prefix}" in f"/{rel_path}":
                return True
    return False


def load_repo_ignore_patterns(repo_root: Path) -> list[str]:
    """Load non-negated rules from .ignore / .repomixignore so chunking matches Repomix."""
    patterns: list[str] = []
    for filename in (".ignore", ".repomixignore"):
        ignore_file = repo_root / filename
        if not ignore_file.is_file():
            continue
        try:
            for line in ignore_file.read_text(encoding="utf-8", errors="ignore").splitlines():
                stripped = line.strip()
                if not stripped or stripped.startswith("#") or stripped.startswith("!"):
                    continue
                patterns.append(normalize_pattern(stripped.lstrip("/"), repo_root))
        except OSError:
            continue
    return patterns


def discover_repo_files(repo_root: Path) -> list[str]:
    try:
        res = subprocess.run(
            ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"],
            cwd=repo_root,
            capture_output=True,
            check=True,
        )
        raw = res.stdout.decode("utf-8", errors="surrogateescape")
        return [p for p in raw.split("\0") if p and (repo_root / p).is_file()]
    except (subprocess.CalledProcessError, FileNotFoundError):
        files: list[str] = []
        for dirpath, dirnames, filenames in os.walk(repo_root):
            dirnames[:] = [d for d in sorted(dirnames) if not d.startswith(".")]
            for fn in sorted(filenames):
                full = Path(dirpath) / fn
                files.append(full.relative_to(repo_root).as_posix())
        return files


def partition_files(
    all_files: list[str],
    repo_root: Path,
    out_dir_rel: str | None,
    include_globs: list[str],
    explicit_exact_files: set[str],
    extra_ignores: list[str],
    no_docs: bool,
    max_file_bytes: int,
) -> tuple[list[str], list[str], list[tuple[str, int]]]:
    ignores = (
        list(DEFAULT_IGNORE_PATTERNS)
        + load_repo_ignore_patterns(repo_root)
        + [normalize_pattern(p, repo_root) for p in extra_ignores]
    )
    if out_dir_rel:
        ignores.append(f"{out_dir_rel.rstrip('/')}/*")

    prod_files: list[str] = []
    test_files: list[str] = []
    skipped_large: list[tuple[str, int]] = []

    for rel in all_files:
        if include_globs and not matches_any(rel, include_globs):
            continue
        if rel not in explicit_exact_files and matches_any(rel, ignores):
            continue
        if no_docs and rel not in ROOT_PRIORITY_FILES:
            if rel.lower().startswith("docs/") or rel.lower().endswith(".md"):
                continue

        full = repo_root / rel
        if not full.is_file() or is_probably_binary(full):
            continue

        size = full.stat().st_size
        if max_file_bytes > 0 and size > max_file_bytes and rel not in explicit_exact_files:
            skipped_large.append((rel, size))
            continue

        if is_test_path(rel):
            test_files.append(rel)
        else:
            prod_files.append(rel)

    def sort_key(p: str) -> tuple[int, str]:
        if p in ROOT_PRIORITY_FILES:
            return (0, p.lower())
        if p.lower().startswith("docs/"):
            return (1, p.lower())
        return (2, p.lower())

    prod_files.sort(key=sort_key)
    test_files.sort(key=lambda p: p.lower())
    return prod_files, test_files, skipped_large


def estimate_output_bytes(rel_path: str, repo_root: Path, compress: bool, remove_comments: bool) -> int:
    raw = (repo_root / rel_path).stat().st_size
    ext = Path(rel_path).suffix.lower()
    if compress and ext in COMPRESSIBLE_CODE_EXTS:
        ratio = 0.28 if remove_comments else 0.45
    elif remove_comments and ext in COMPRESSIBLE_CODE_EXTS:
        ratio = 0.90
    else:
        ratio = 1.15
    return max(256, int(raw * ratio) + 180)


def initial_chunks(
    files: list[str],
    repo_root: Path,
    target_bytes: int,
    compress: bool,
    remove_comments: bool,
) -> list[list[str]]:
    chunks: list[list[str]] = []
    current: list[str] = []
    current_est = 1024

    for rel in files:
        est = estimate_output_bytes(rel, repo_root, compress, remove_comments)
        if current and (current_est + est > target_bytes):
            chunks.append(current)
            current = [rel]
            current_est = 1024 + est
        else:
            current.append(rel)
            current_est += est

    if current:
        chunks.append(current)
    return chunks


def run_repomix(
    files: list[str],
    output_path: Path,
    repo_root: Path,
    compress: bool,
    remove_comments: bool,
    keep_summary: bool,
    repomix_bin: list[str],
) -> tuple[int, int, int]:
    """Run Repomix on `files` and return (size_bytes, actual_file_count, token_count)."""
    cmd = [
        *repomix_bin,
        "--stdin",
        "--style", "xml",
        "--output-show-line-numbers",
        "--no-git-sort-by-changes",
        "-o",
        str(output_path),
    ]
    if not keep_summary:
        cmd.append("--no-file-summary")
    if compress:
        cmd.append("--compress")
    if remove_comments:
        cmd.append("--remove-comments")

    stdin_payload = ("\n".join(files) + "\n").encode("utf-8")
    res = subprocess.run(cmd, input=stdin_payload, cwd=repo_root, capture_output=True)
    if res.returncode != 0:
        sys.stderr.write(res.stderr.decode("utf-8", errors="replace"))
        raise RuntimeError(f"repomix failed (exit {res.returncode}) for {output_path.name}")

    size = output_path.stat().st_size
    content = output_path.read_text(encoding="utf-8", errors="ignore")
    actual_files = len(FILE_TAG_RE.findall(content))

    stdout_text = res.stdout.decode("utf-8", errors="ignore")
    tok_match = TOKEN_COUNT_RE.search(stdout_text)
    tokens = int(tok_match.group(1).replace(",", "")) if tok_match else size // 4
    return size, actual_files, tokens


def build_verified_packs(
    chunks: list[list[str]],
    out_dir: Path,
    prefix: str,
    repo_root: Path,
    max_bytes: int,
    compress: bool,
    remove_comments: bool,
    keep_summary: bool,
    repomix_bin: list[str],
) -> list[PackResult]:
    verified: list[PackResult] = []
    queue: list[list[str]] = list(chunks)
    tmp_path = out_dir / f".{prefix}-tmp.xml"

    while queue:
        group = queue.pop(0)
        size, actual_files, tokens = run_repomix(
            group, tmp_path, repo_root, compress, remove_comments, keep_summary, repomix_bin
        )

        if actual_files == 0:
            if tmp_path.exists():
                tmp_path.unlink()
            continue

        if size > max_bytes and len(group) > 1:
            mid = len(group) // 2
            queue.insert(0, group[mid:])
            queue.insert(0, group[:mid])
            continue

        part_idx = len(verified) + 1
        final_path = out_dir / f"{prefix}-part{part_idx:02d}.xml"
        tmp_path.replace(final_path)
        verified.append(
            PackResult(
                path=final_path,
                size_bytes=size,
                file_count=actual_files,
                tokens=tokens,
                first_file=group[0],
                last_file=group[-1],
            )
        )

        if size > max_bytes and len(group) == 1:
            print(
                f"  [WARN] Single file exceeds --max-kb ({size / 1024:.1f} KB): {group[0]}",
                file=sys.stderr,
            )

    if tmp_path.exists():
        tmp_path.unlink()

    # If a group fits cleanly into one file, drop the -part01 suffix
    if len(verified) == 1:
        single_path = out_dir / f"{prefix}.xml"
        verified[0].path.replace(single_path)
        verified[0].path = single_path

    return verified


def resolve_repomix_bin(repo_root: Path) -> list[str]:
    local_bin = repo_root / "node_modules" / ".bin" / "repomix"
    if local_bin.is_file() and os.access(local_bin, os.X_OK):
        return [str(local_bin)]
    if shutil.which("repomix"):
        return ["repomix"]
    if shutil.which("npx"):
        return ["npx", "--yes", "repomix"]
    sys.exit("Error: neither `repomix` nor `npx` found in PATH.")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(
        description="One-command, Gemini-browser-optimized, size-verified Repomix packer."
    )
    p.add_argument(
        "--max-kb",
        type=int,
        default=DEFAULT_MAX_KB,
        help=f"Hard ceiling per output XML in KB (default: {DEFAULT_MAX_KB})",
    )
    p.add_argument(
        "--max-file-kb",
        type=int,
        default=DEFAULT_MAX_FILE_KB,
        help=f"Skip single files larger than N KB (default: {DEFAULT_MAX_FILE_KB}; 0 disables)",
    )
    p.add_argument(
        "--compress",
        action="store_true",
        help="Enable Tree-sitter skeleton compression (Stage 1 for large repos).",
    )
    p.add_argument(
        "--remove-comments",
        action="store_true",
        help="Strip code comments to reduce token count.",
    )
    p.add_argument(
        "--include-tests",
        action="store_true",
        help="Also generate separate <prefix>-tests*.xml pack(s) for test files.",
    )
    p.add_argument(
        "--tests-only",
        action="store_true",
        help="Pack only test files into <prefix>-tests*.xml.",
    )
    p.add_argument(
        "--no-docs",
        action="store_true",
        help="Exclude docs/ and non-root Markdown files.",
    )
    p.add_argument(
        "--keep-summary",
        action="store_true",
        help="Keep Repomix's <file_summary> boilerplate block (stripped by default).",
    )
    p.add_argument(
        "--include",
        action="append",
        default=[],
        help="Comma-separated directory/glob(s) to include (repeatable).",
    )
    p.add_argument(
        "--ignore",
        action="append",
        default=[],
        help="Additional comma-separated ignore glob(s) (repeatable).",
    )
    p.add_argument(
        "--out-dir",
        type=Path,
        default=Path("tmp/repomix-packs"),
        help="Output directory for generated XML packs (default: tmp/repomix-packs)",
    )
    p.add_argument(
        "--prefix",
        type=str,
        default=None,
        help="Output filename prefix (default: <repo-name>)",
    )
    p.add_argument(
        "--dry-run",
        action="store_true",
        help="Print planned packs without invoking repomix.",
    )
    p.add_argument(
        "paths",
        nargs="*",
        help="Optional explicit file paths, directories, or globs to pack.",
    )
    return p.parse_args()


def clean_old_outputs(out_dir: Path, prefix: str) -> None:
    for pattern in (f"{prefix}.xml", f"{prefix}-part*.xml"):
        for old in out_dir.glob(pattern):
            old.unlink()


def main() -> None:
    args = parse_args()
    repo_root = Path.cwd()
    base_prefix = args.prefix or repo_root.name.lower().replace(" ", "-")
    if args.compress and not args.prefix:
        base_prefix = f"{base_prefix}-skeleton"

    max_bytes = args.max_kb * 1024
    target_bytes = int(max_bytes * 0.88)
    max_file_bytes = max(0, args.max_file_kb) * 1024

    out_dir_rel: str | None = None
    try:
        out_dir_rel = args.out_dir.resolve().relative_to(repo_root.resolve()).as_posix()
    except ValueError:
        pass

    raw_includes: list[str] = []
    for item in args.include:
        raw_includes.extend(g.strip() for g in item.split(",") if g.strip())
    for item in args.paths:
        raw_includes.append(item.strip())

    include_globs = [normalize_pattern(g, repo_root) for g in raw_includes if g]
    explicit_exact_files = {
        g.lstrip("./") for g in raw_includes if g and (repo_root / g.lstrip("./")).is_file()
    }

    extra_ignores: list[str] = []
    for item in args.ignore:
        extra_ignores.extend(g.strip() for g in item.split(",") if g.strip())

    all_files = discover_repo_files(repo_root)
    prod_files, test_files, skipped_large = partition_files(
        all_files=all_files,
        repo_root=repo_root,
        out_dir_rel=out_dir_rel,
        include_globs=include_globs,
        explicit_exact_files=explicit_exact_files,
        extra_ignores=extra_ignores,
        no_docs=args.no_docs,
        max_file_bytes=max_file_bytes,
    )

    # Determine pack groups: (group_label, file_prefix, file_list)
    groups: list[tuple[str, str, list[str]]] = []
    if args.tests_only:
        if test_files:
            groups.append(("tests", f"{base_prefix}-tests", test_files))
    elif include_globs and not prod_files and test_files:
        # User explicitly targeted test path(s) via positional args / --include
        groups.append(("tests", f"{base_prefix}-tests", test_files))
    else:
        if prod_files:
            groups.append(("source", base_prefix, prod_files))
        if args.include_tests and test_files:
            groups.append(("tests", f"{base_prefix}-tests", test_files))

    if not groups:
        sys.exit("No files matched the selection criteria.")

    if skipped_large:
        print(f"Skipped {len(skipped_large)} file(s) over --max-file-kb ({args.max_file_kb} KB):")
        for rel, sz in skipped_large[:10]:
            print(f"  [SKIP] {rel} ({sz / 1024:.1f} KB)")
        if len(skipped_large) > 10:
            print(f"  ... and {len(skipped_large) - 10} more (pass --max-file-kb 0 to include)")

    mode = "compressed" if args.compress else "full uncompressed"

    if args.dry_run:
        for label, g_prefix, files in groups:
            chunks = initial_chunks(files, repo_root, target_bytes, args.compress, args.remove_comments)
            est_total_kb = sum(
                estimate_output_bytes(f, repo_root, args.compress, args.remove_comments) for f in files
            ) / 1024
            print(
                f"Dry run [{label}] ({mode}): {len(files)} files -> {len(chunks)} pack(s) "
                f"(~{est_total_kb:.1f} KB, ~{int(est_total_kb * 256):,} est. tokens, cap {args.max_kb} KB):"
            )
            for idx, grp in enumerate(chunks, 1):
                name = f"{g_prefix}.xml" if len(chunks) == 1 else f"{g_prefix}-part{idx:02d}.xml"
                est_kb = sum(
                    estimate_output_bytes(f, repo_root, args.compress, args.remove_comments) for f in grp
                ) / 1024
                print(f"  {name:<42} ~{est_kb:6.1f} KB  ({len(grp):3d} files)  [{grp[0]} ... {grp[-1]}]")
        return

    repomix_bin = resolve_repomix_bin(repo_root)
    args.out_dir.mkdir(parents=True, exist_ok=True)

    all_packs: list[PackResult] = []
    for label, g_prefix, files in groups:
        clean_old_outputs(args.out_dir, g_prefix)
        chunks = initial_chunks(files, repo_root, target_bytes, args.compress, args.remove_comments)
        print(f"Packing {label}: {len(files)} files ({mode}, cap {args.max_kb} KB)...")
        packs = build_verified_packs(
            chunks=chunks,
            out_dir=args.out_dir,
            prefix=g_prefix,
            repo_root=repo_root,
            max_bytes=max_bytes,
            compress=args.compress,
            remove_comments=args.remove_comments,
            keep_summary=args.keep_summary,
            repomix_bin=repomix_bin,
        )
        all_packs.extend(packs)

    total_kb = sum(p.size_bytes for p in all_packs) / 1024
    total_files = sum(p.file_count for p in all_packs)
    total_tokens = sum(p.tokens for p in all_packs)

    print(
        f"\nGenerated {len(all_packs)} Gemini-ready pack(s) "
        f"({total_files} files, {total_kb:.1f} KB, ~{total_tokens:,} tokens):"
    )
    for pack in all_packs:
        print(
            f"  {pack.path.as_posix():<46} {pack.size_bytes / 1024:6.1f} KB  "
            f"~{pack.tokens:7,} tok  ({pack.file_count:3d} files)  [{pack.first_file} ... {pack.last_file}]"
        )

    if len(all_packs) > GEMINI_SAFE_PACK_LIMIT:
        print(
            f"\n[NOTE] {len(all_packs)} packs exceeds the recommended {GEMINI_SAFE_PACK_LIMIT}-file slot budget "
            f"(Gemini web caps prompts at 10 attachments). Re-run with --max-kb 2500 or --compress.",
            file=sys.stderr,
        )
    if total_tokens > GEMINI_SAFE_TOKEN_LIMIT and not args.compress:
        print(
            f"\n[NOTE] ~{total_tokens:,} tokens exceeds the ~{GEMINI_SAFE_TOKEN_LIMIT:,}-token single-prompt "
            "sweet spot. Consider a 2-stage workflow: run with --compress first, then pack hot directories.",
            file=sys.stderr,
        )


if __name__ == "__main__":
    main()