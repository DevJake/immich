import argparse
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

import tree_sitter_language_pack as tslp

STRIP_SUBJECT = "chore(fork): strip mobile comments"

LANGUAGE_BY_SUFFIX = {
    ".dart": "dart",
    ".swift": "swift",
    ".kt": "kotlin",
    ".kts": "kotlin",
    ".gradle": "groovy",
    ".h": "objc",
    ".m": "objc",
    ".mm": "objc",
    ".c": "c",
    ".js": "javascript",
    ".mjs": "javascript",
    ".cjs": "javascript",
    ".py": "python",
    ".sh": "bash",
    ".rb": "ruby",
}

RUBY_FILENAMES = {
    "Podfile",
    "Gemfile",
    "Fastfile",
    "Appfile",
    "Matchfile",
    "Pluginfile",
    "Snapfile",
    "Deliverfile",
    "Scanfile",
    "Gymfile",
}

COMMENT_NODE_TYPES = {
    "comment",
    "documentation_comment",
    "line_comment",
    "block_comment",
    "multiline_comment",
}

DIRECTIVE_PATTERNS = {
    "dart": r"//\s*(ignore:|ignore_for_file:|coverage:ignore|@dart\s*=|dart\s+format\b)",
    "swift": r"//\s*(swift-tools-version|swiftlint:|swift-format-ignore|sourcery:|periphery:)",
    "kotlin": r"(//|/\*)\s*(ktlint-|noinspection\b|detekt:)",
    "groovy": r"//\s*noinspection\b",
    "objc": r"(//|/\*)\s*(NOLINT|clang-format\s+(on|off))",
    "c": r"(//|/\*)\s*(NOLINT|clang-format\s+(on|off))",
    "javascript": r"(//|/\*)\s*(eslint|@ts-|prettier-ignore|[#@]__PURE__|istanbul\s|c8\s|global\s)",
    "python": r"#\s*(type:|noqa\b|pyright:|mypy:|pragma:|-\*-|fmt:|pylint:|ruff:)",
    "bash": r"#\s*shellcheck\s",
    "ruby": r"#\s*(frozen_string_literal:|encoding:|rubocop:|-\*-)",
}

LICENCE_HEADER = re.compile(rb"copyright|spdx-license-identifier|licensed under", re.IGNORECASE)

OPENERS = b"([{"
CLOSERS = b")]},;."


@dataclass(frozen=True)
class Comment:
    start: int
    end: int
    line: int
    text: bytes
    kept: bool


class UnsafeStrip(Exception):
    pass


def language_for(path):
    name = Path(path).name
    if name in RUBY_FILENAMES:
        return "ruby"
    return LANGUAGE_BY_SUFFIX.get(Path(path).suffix)


def _parse(language, source):
    return tslp.get_parser(language).parse(source)


def _comment_nodes(node):
    stack = [node]
    found = []
    while stack:
        current = stack.pop()
        if current.type in COMMENT_NODE_TYPES:
            found.append(current)
            continue
        stack.extend(reversed(current.children))
    return sorted(found, key=lambda n: n.start_byte)


def _is_directive(language, text):
    pattern = DIRECTIVE_PATTERNS.get(language)
    return bool(pattern and re.match(pattern.encode(), text))


def _is_shebang(node, text):
    return node.start_byte == 0 and text.startswith(b"#!")


def _is_licence_header(source, node, text, preceding):
    return (
        bool(LICENCE_HEADER.search(text))
        and all(p.kept for p in preceding)
        and _only_comments_before(source, node, preceding)
    )


def _only_comments_before(source, node, preceding):
    cursor = 0
    for earlier in preceding:
        if source[cursor : earlier.start].strip():
            return False
        cursor = earlier.end
    return source[cursor : node.start_byte].strip() == b""


def find_comments(language, source):
    tree = _parse(language, source)
    comments = []
    for node in _comment_nodes(tree.root_node):
        text = source[node.start_byte : node.end_byte]
        kept = (
            _is_shebang(node, text)
            or _is_directive(language, text)
            or _is_licence_header(source, node, text, comments)
        )
        comments.append(Comment(node.start_byte, node.end_byte, node.start_point[0] + 1, text, kept))
    return comments


def _code_tokens(language, source):
    tree = _parse(language, source)
    tokens = []
    stack = [tree.root_node]
    while stack:
        node = stack.pop()
        if node.type in COMMENT_NODE_TYPES:
            continue
        if node.child_count == 0:
            if node.text.strip():
                tokens.append((node.type, node.text))
            continue
        stack.extend(reversed(node.children))
    return tokens, tree.root_node.has_error


def _line_bounds(buffer, start, end):
    line_start = buffer.rfind(b"\n", 0, start) + 1
    newline = buffer.find(b"\n", end)
    line_end = len(buffer) if newline == -1 else newline
    return line_start, line_end


def _previous_line(buffer, position):
    if position == 0:
        return None
    previous_start = buffer.rfind(b"\n", 0, position - 1) + 1
    return buffer[previous_start : position - 1]


def _remove_whole_lines(buffer, line_start, line_end):
    removal_end = min(line_end + 1, len(buffer))
    del buffer[line_start:removal_end]
    position = line_start
    following_end = buffer.find(b"\n", position)
    following = buffer[position : len(buffer) if following_end == -1 else following_end]
    if following.strip() == b"" and following_end != -1:
        previous = _previous_line(buffer, position)
        if previous is None or previous.strip() == b"" or previous.rstrip()[-1:] in (b"{", b"(", b"["):
            del buffer[position : following_end + 1]
    if buffer[position:].strip() == b"" and buffer[:position].strip():
        del buffer[len(buffer[:position].rstrip()) :]
        buffer.extend(b"\n")


def _is_word_byte(value):
    return value is not None and (chr(value).isalnum() or value in b"_$")


def _remove_inline(buffer, start, end):
    if b"\n" in buffer[start:end]:
        line_start = buffer.rfind(b"\n", 0, start) + 1
        indent = re.match(rb"[ \t]*", bytes(buffer[line_start:start])).group(0)
        while start > line_start and buffer[start - 1] in b" \t":
            start -= 1
        while end < len(buffer) and buffer[end] in b" \t":
            end += 1
        buffer[start:end] = b"\n" + indent
        return
    comment_end = end
    while end < len(buffer) and buffer[end] in b" \t":
        end += 1
    spaces_after = end > comment_end
    after = buffer[end] if end < len(buffer) else None
    if after is not None and after in CLOSERS:
        while start > 0 and buffer[start - 1] in b" \t":
            start -= 1
        buffer[start:end] = b""
        return
    left = buffer[start - 1] if start > 0 else None
    if left is None or left in OPENERS or left in b" \t\n":
        buffer[start:end] = b""
    elif spaces_after or (_is_word_byte(left) and _is_word_byte(after)):
        buffer[start:end] = b" "
    else:
        buffer[start:end] = b""


def _remove(buffer, start, end):
    line_start, line_end = _line_bounds(buffer, start, end)
    before = buffer[line_start:start]
    after = buffer[end:line_end]
    if before.strip() == b"" and after.strip() == b"":
        _remove_whole_lines(buffer, line_start, line_end)
    elif after.strip() == b"":
        trimmed = len(before.rstrip())
        del buffer[line_start + trimmed : end]
    else:
        _remove_inline(buffer, start, end)


def strip_source(language, source):
    comments = [c for c in find_comments(language, source) if not c.kept]
    if not comments:
        return source
    buffer = bytearray(source)
    for comment in reversed(comments):
        _remove(buffer, comment.start, comment.end)
    stripped = bytes(buffer)
    before_tokens, before_error = _code_tokens(language, source)
    after_tokens, after_error = _code_tokens(language, stripped)
    if before_tokens != after_tokens:
        raise UnsafeStrip("the code token stream would change")
    kept_before = [c.text for c in find_comments(language, source) if c.kept]
    kept_after = [c.text for c in find_comments(language, stripped) if c.kept]
    if kept_before != kept_after or remaining_comments(language, stripped):
        raise UnsafeStrip("the kept comments would change")
    if after_error and not before_error:
        raise UnsafeStrip("the stripped file no longer parses")
    return stripped


def remaining_comments(language, source):
    return [c for c in find_comments(language, source) if not c.kept]


def _git(root, *args):
    return subprocess.run(["git", "-C", str(root), *args], check=True, capture_output=True).stdout


def _repo_root():
    return Path(_git(Path.cwd(), "rev-parse", "--show-toplevel").decode().strip())


def _tracked(root, paths):
    listed = _git(root, "ls-files", "-z", "--", *paths).split(b"\0")
    return [p.decode() for p in listed if p and language_for(p.decode())]


def _staged(root, paths):
    listed = _git(root, "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z", "--", *paths).split(b"\0")
    return [p.decode() for p in listed if p and language_for(p.decode())]


def _report(path, comments):
    for comment in comments:
        first_line = comment.text.split(b"\n", 1)[0].decode("utf-8", "replace")
        print(f"{path}:{comment.line}: {first_line}")


def check(root, paths, staged):
    failures = 0
    files = _staged(root, paths) if staged else _tracked(root, paths)
    for path in files:
        source = _git(root, "show", f":{path}") if staged else (root / path).read_bytes()
        found = remaining_comments(language_for(path), source)
        _report(path, found)
        failures += len(found)
    if failures:
        print(
            f"{failures} comment(s) left in mobile source; run scripts/fork/strip-mobile-comments to remove them",
            file=sys.stderr,
        )
    return 1 if failures else 0


def _package_root(root, path):
    for directory in (root / path).parents:
        if (directory / "pubspec.yaml").is_file():
            return directory if (directory / ".dart_tool" / "package_config.json").is_file() else None
        if directory == root:
            return None
    return None


def _unused_import_lines(dart, package, paths):
    result = subprocess.run(
        [dart, "analyze", "--format=machine", *map(str, paths)], cwd=package, capture_output=True, text=True
    )
    found = {}
    for line in (result.stdout + result.stderr).splitlines():
        fields = line.split("|")
        if len(fields) >= 8 and fields[2] == "UNUSED_IMPORT":
            found.setdefault(Path(fields[3]), set()).add(int(fields[4]))
    return found


def remove_imports_at_lines(source, lines):
    tree = _parse("dart", source)
    spans = [
        (node.start_byte, node.end_byte)
        for node in tree.root_node.children
        if node.type == "import_or_export"
        and source[node.start_byte : node.start_byte + 6] == b"import"
        and any(node.start_point[0] + 1 <= line <= node.end_point[0] + 1 for line in lines)
    ]
    buffer = bytearray(source)
    for start, end in reversed(spans):
        line_start, line_end = _line_bounds(buffer, start, end)
        _remove_whole_lines(buffer, line_start, line_end)
    return bytes(buffer)


def _remove_unused_imports(root, dart, package, files):
    for path, lines in _unused_import_lines(dart, package, [root / f for f in files]).items():
        path.write_bytes(remove_imports_at_lines(path.read_bytes(), lines))


def _tidy_dart(root, files):
    dart = shutil.which("dart")
    packages = {f: _package_root(root, f) for f in files} if dart else {f: None for f in files}
    resolved = [f for f, package in packages.items() if package]
    skipped = len(files) - len(resolved)
    if skipped:
        print(
            f"strip-mobile-comments: {skipped} Dart file(s) left untidied (needs dart on PATH and flutter pub get)",
            file=sys.stderr,
        )
    for package in sorted({packages[f] for f in resolved}):
        in_package = [f for f in resolved if packages[f] == package]
        _remove_unused_imports(root, dart, package, in_package)
    if resolved:
        subprocess.run([dart, "format", *resolved], cwd=root, check=True, capture_output=True)


def strip(root, paths, format_dart):
    changed = []
    refused = []
    removed = 0
    for path in _tracked(root, paths):
        file = root / path
        source = file.read_bytes()
        language = language_for(path)
        count = len(remaining_comments(language, source))
        if not count:
            continue
        try:
            stripped = strip_source(language, source)
        except UnsafeStrip as reason:
            refused.append(path)
            print(f"{path}: refused, {reason}", file=sys.stderr)
            continue
        file.write_bytes(stripped)
        changed.append(path)
        removed += count
    dart_files = [p for p in changed if p.endswith(".dart")]
    if format_dart and dart_files:
        _tidy_dart(root, dart_files)
    kept = sum(
        len([c for c in find_comments(language_for(p), (root / p).read_bytes()) if c.kept])
        for p in _tracked(root, paths)
    )
    print(f"files changed: {len(changed)}, comments removed: {removed}, directives kept: {kept}, refused: {len(refused)}")
    return 2 if refused else 0


def main(argv=None):
    parser = argparse.ArgumentParser(prog="strip-mobile-comments")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--staged", action="store_true")
    parser.add_argument("--no-format", action="store_true")
    parser.add_argument("paths", nargs="*", default=["mobile"])
    args = parser.parse_args(argv)
    root = _repo_root()
    if args.check or args.staged:
        return check(root, args.paths, args.staged)
    return strip(root, args.paths, not args.no_format)


if __name__ == "__main__":
    sys.exit(main())
