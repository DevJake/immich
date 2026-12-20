import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
sys.path.insert(0, str(HERE))

import strip

FIXTURES = sorted((HERE / "fixtures").glob("*.in"))
GLOBAL_HOOKS = Path("/home/dev/.config/foreman/git-hooks")
TOOLING = [
    ".githooks/pre-commit",
    "scripts/fork/strip-mobile-comments",
    "scripts/fork/strip/strip.py",
    "scripts/fork/strip/requirements.txt",
    "scripts/fork/strip/install-hook.sh",
    "scripts/fork/follow-upstream.sh",
]


def language_of(fixture):
    return strip.language_for(fixture.name.removesuffix(".in"))


def expected_of(fixture):
    return fixture.with_suffix(".out").read_bytes()


@pytest.mark.parametrize("fixture", FIXTURES, ids=lambda f: f.name)
def test_strips_fixture_to_expected_output(fixture):
    assert strip.strip_source(language_of(fixture), fixture.read_bytes()) == expected_of(fixture)


@pytest.mark.parametrize("fixture", FIXTURES, ids=lambda f: f.name)
def test_stripping_twice_changes_nothing(fixture):
    once = strip.strip_source(language_of(fixture), fixture.read_bytes())
    assert strip.strip_source(language_of(fixture), once) == once


@pytest.mark.parametrize("fixture", FIXTURES, ids=lambda f: f.name)
def test_input_fixture_has_comments_and_output_has_none(fixture):
    assert strip.remaining_comments(language_of(fixture), fixture.read_bytes())
    assert strip.remaining_comments(language_of(fixture), expected_of(fixture)) == []


@pytest.mark.parametrize(
    ("language", "kept"),
    [
        ("dart", b"// ignore: unused_element"),
        ("dart", b"// ignore_for_file: avoid_print"),
        ("dart", b"// coverage:ignore-start"),
        ("dart", b"// @dart=3.6"),
        ("dart", b"// dart format off"),
        ("swift", b"// swift-tools-version:5.9"),
        ("swift", b"// swiftlint:disable:next force_cast"),
        ("kotlin", b"// ktlint-disable no-wildcard-imports"),
        ("bash", b"# shellcheck disable=SC2034"),
        ("python", b"# noqa: F401"),
        ("javascript", b"/* eslint-disable no-console */"),
    ],
)
def test_keeps_directive(language, kept):
    source = b"x\n" + kept + b"\n"
    if language == "dart":
        source = b"var x = 1;\n" + kept + b"\nvar y = 2;\n"
    assert strip.remaining_comments(language, source) == []
    assert kept in strip.strip_source(language, source)


def test_ordinary_comment_that_mentions_ignore_is_removed():
    source = b"var x = 1;\n// ignore invalid entries\nvar y = 2;\n"
    assert strip.strip_source("dart", source) == b"var x = 1;\nvar y = 2;\n"


def test_mark_comment_is_removed():
    assert strip.strip_source("swift", b"// MARK: - Section\nlet a = 1\n") == b"let a = 1\n"


def test_licence_header_is_kept_only_at_the_top_of_a_file():
    source = b"// Copyright 2024 Example\nlet a = 1\n// Copyright later\n"
    assert strip.strip_source("swift", source) == b"// Copyright 2024 Example\nlet a = 1\n"


def test_refuses_a_strip_that_would_merge_tokens():
    with pytest.raises(strip.UnsafeStrip):
        strip.strip_source("javascript", b"const x = a -/* c */- b;\n")


def test_maps_mobile_source_files_to_languages():
    assert strip.language_for("mobile/lib/main.dart") == "dart"
    assert strip.language_for("mobile/ios/Runner/AppDelegate.swift") == "swift"
    assert strip.language_for("mobile/android/app/src/Main.kt") == "kotlin"
    assert strip.language_for("mobile/ios/Podfile") == "ruby"
    assert strip.language_for("mobile/android/app/build.gradle") == "groovy"
    assert strip.language_for("mobile/pubspec.yaml") is None


def clean_env(home):
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env["HOME"] = str(home)
    env["GIT_CONFIG_NOSYSTEM"] = "1"
    env.setdefault("UV_CACHE_DIR", str(Path.home() / ".cache" / "uv"))
    return env


def git(repo, env, *args, check=True):
    return subprocess.run(["git", "-C", str(repo), *args], env=env, check=check, capture_output=True, text=True)


def make_repo(tmp_path, hooks_path=None):
    home = tmp_path / "home"
    home.mkdir()
    repo = tmp_path / "repo"
    env = clean_env(home)
    subprocess.run(["git", "init", "-q", "-b", "main", str(repo)], env=env, check=True)
    for key, value in [
        ("user.name", "Test"),
        ("user.email", "test@example.invalid"),
        ("commit.gpgsign", "false"),
    ]:
        git(repo, env, "config", key, value)
    if hooks_path:
        git(repo, env, "config", "core.hooksPath", str(hooks_path))
    for relative in TOOLING:
        target = repo / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(REPO / relative, target)
    return repo, env


def write(repo, relative, text):
    path = repo / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def run_tool(repo, env, *args):
    return subprocess.run(
        [str(repo / "scripts/fork/strip-mobile-comments"), *args],
        cwd=repo,
        env={**env, "HOME": os.environ.get("HOME", "")},
        capture_output=True,
        text=True,
    )


def test_check_lists_file_and_line_of_each_comment(tmp_path):
    repo, env = make_repo(tmp_path)
    write(repo, "mobile/lib/a.dart", "var a = 1;\n\nvar b = 2; // trailing\n")
    write(repo, "mobile/lib/clean.dart", "var c = 3;\n")
    git(repo, env, "add", "-A")
    result = run_tool(repo, env, "--check")
    assert result.returncode == 1
    assert result.stdout == "mobile/lib/a.dart:3: // trailing\n"


def test_check_passes_on_clean_mobile_tree(tmp_path):
    repo, env = make_repo(tmp_path)
    write(repo, "mobile/lib/clean.dart", "var c = 3;\n")
    write(repo, "mobile/pubspec.yaml", "# yaml is not source\nname: x\n")
    git(repo, env, "add", "-A")
    assert run_tool(repo, env, "--check").returncode == 0


def test_staged_check_reads_the_index_not_the_working_tree(tmp_path):
    repo, env = make_repo(tmp_path)
    write(repo, "mobile/lib/a.dart", "// staged comment\nvar a = 1;\n")
    git(repo, env, "add", "-A")
    write(repo, "mobile/lib/a.dart", "var a = 1;\n")
    result = run_tool(repo, env, "--staged")
    assert result.returncode == 1
    assert "mobile/lib/a.dart:1: // staged comment" in result.stdout


def test_strip_command_rewrites_tracked_files_and_is_idempotent(tmp_path):
    repo, env = make_repo(tmp_path)
    write(repo, "mobile/lib/a.dart", "// gone\nvar a = 1; // gone\n")
    write(repo, "mobile/ios/A.swift", "/* a /* b */ c */\nlet s = \"// kept\"\n")
    git(repo, env, "add", "-A")
    first = run_tool(repo, env, "--no-format")
    assert first.returncode == 0, first.stderr
    assert "files changed: 2, comments removed: 3" in first.stdout
    assert (repo / "mobile/lib/a.dart").read_text() == "var a = 1;\n"
    assert (repo / "mobile/ios/A.swift").read_text() == 'let s = "// kept"\n'
    second = run_tool(repo, env, "--no-format")
    assert "files changed: 0, comments removed: 0" in second.stdout
    assert run_tool(repo, env, "--check").returncode == 0


def commit_with_comment_then_install(repo, env):
    write(repo, "mobile/lib/a.dart", "// old comment\nvar a = 1;\n")
    git(repo, env, "add", "-A")
    git(repo, env, "commit", "-q", "-m", "seed")
    installed = subprocess.run(
        ["bash", str(repo / "scripts/fork/strip/install-hook.sh")], cwd=repo, env=env, capture_output=True, text=True
    )
    assert installed.returncode == 0, installed.stderr


def assert_commit_rejected_then_accepted(repo, env):
    write(repo, "mobile/lib/a.dart", "// old comment\nvar a = 2;\n")
    git(repo, env, "add", "-A")
    rejected = git(repo, env, "commit", "-q", "-m", "change", check=False)
    assert rejected.returncode != 0
    assert "mobile/lib/a.dart:1: // old comment" in rejected.stdout + rejected.stderr
    write(repo, "mobile/lib/a.dart", "var a = 2;\n")
    git(repo, env, "add", "-A")
    accepted = git(repo, env, "commit", "-q", "-m", "change", check=False)
    assert accepted.returncode == 0, accepted.stdout + accepted.stderr


def test_pre_commit_rejects_staged_mobile_comment_with_repo_hooks(tmp_path):
    repo, env = make_repo(tmp_path)
    commit_with_comment_then_install(repo, env)
    assert_commit_rejected_then_accepted(repo, env)


@pytest.mark.skipif(not GLOBAL_HOOKS.is_dir(), reason="no global foreman hooks on this machine")
def test_pre_commit_rejects_staged_mobile_comment_through_global_hooks_path(tmp_path):
    repo, env = make_repo(tmp_path, hooks_path=GLOBAL_HOOKS)
    commit_with_comment_then_install(repo, env)
    assert_commit_rejected_then_accepted(repo, env)


def test_pre_commit_ignores_commits_without_mobile_changes(tmp_path):
    repo, env = make_repo(tmp_path)
    commit_with_comment_then_install(repo, env)
    write(repo, "server/a.ts", "const a = 1;\n")
    git(repo, env, "add", "server/a.ts")
    assert git(repo, env, "commit", "-q", "-m", "server", check=False).returncode == 0


def port(repo, env, base, source):
    script = repo / "scripts/fork/follow-upstream.sh"
    return subprocess.run(
        ["bash", "-c", f'source "{script}" && port_commits "$1" "$2"', "port", base, source],
        cwd=repo,
        env={**env, "IMMICH_FORK_STRIP": str(REPO / "scripts/fork/strip-mobile-comments"), "PATH": os.environ["PATH"]},
        capture_output=True,
        text=True,
    )


def subjects(repo, env, revision_range):
    return git(repo, env, "log", "--reverse", "--format=%s", revision_range).stdout.splitlines()


def build_fork_history(repo, env):
    write(repo, "mobile/lib/a.dart", "// head\nvar a = 1;\n// about b\nvar b = 2;\nvar c = 3;\n")
    git(repo, env, "add", "-A")
    git(repo, env, "commit", "-q", "-m", "upstream base")
    git(repo, env, "tag", "v1.0.0")
    git(repo, env, "switch", "-q", "-c", "fork")
    write(repo, "mobile/lib/a.dart", "// head\nvar a = 10;\n// about b\nvar b = 2;\nvar c = 3;\n")
    git(repo, env, "commit", "-qam", "feat: pre-strip change")
    git(repo, env, "switch", "-q", "-c", "side")
    write(repo, "mobile/lib/side.dart", "// side note\nvar side = 1;\n")
    git(repo, env, "add", "-A")
    git(repo, env, "commit", "-qm", "feat: side branch")
    git(repo, env, "switch", "-q", "fork")
    git(repo, env, "merge", "-q", "--no-ff", "-m", "Merge side", "side")
    write(repo, "mobile/lib/a.dart", "var a = 10;\nvar b = 2;\nvar c = 3;\n")
    write(repo, "mobile/lib/side.dart", "var side = 1;\n")
    git(repo, env, "commit", "-qam", strip.STRIP_SUBJECT)
    write(repo, "mobile/lib/a.dart", "var a = 10;\nvar b = 20;\nvar c = 3;\n")
    git(repo, env, "commit", "-qam", "feat: post-strip change")
    git(repo, env, "switch", "-q", "-c", "upstream", "v1.0.0")
    write(repo, "mobile/lib/up.dart", "// new upstream comment\nvar up = 1;\n")
    git(repo, env, "add", "-A")
    git(repo, env, "commit", "-qm", "upstream release")
    git(repo, env, "tag", "v1.1.0")
    git(repo, env, "switch", "-q", "-c", "release/v1.1.0", "v1.1.0")


def test_follow_port_replaces_old_strip_commits_and_restrips(tmp_path):
    repo, env = make_repo(tmp_path)
    git(repo, env, "add", "-A")
    git(repo, env, "commit", "-qm", "tooling")
    build_fork_history(repo, env)
    result = port(repo, env, "v1.0.0", "fork")
    assert result.returncode == 0, result.stdout + result.stderr
    ported = subjects(repo, env, "v1.1.0..HEAD")
    assert set(ported[:2]) == {"feat: pre-strip change", "feat: side branch"}
    assert ported[2:] == [strip.STRIP_SUBJECT, "feat: post-strip change"]
    assert git(repo, env, "log", "--merges", "--format=%H", "v1.1.0..HEAD").stdout == ""
    strip_bodies = git(repo, env, "log", f"--grep=^{strip.STRIP_SUBJECT}$", "--format=%b", "v1.1.0..HEAD").stdout
    assert "cherry picked" not in strip_bodies
    assert (repo / "mobile/lib/a.dart").read_text() == "var a = 10;\nvar b = 20;\nvar c = 3;\n"
    assert (repo / "mobile/lib/up.dart").read_text() == "var up = 1;\n"
    assert git(repo, env, "status", "--porcelain").stdout == ""
    assert run_tool(repo, env, "--check").returncode == 0


def port_single_change(tmp_path, base_text):
    repo, env = make_repo(tmp_path)
    write(repo, "mobile/lib/a.dart", base_text)
    git(repo, env, "add", "-A")
    git(repo, env, "commit", "-qm", "base")
    git(repo, env, "tag", "v1.0.0")
    git(repo, env, "switch", "-q", "-c", "fork")
    write(repo, "mobile/lib/b.dart", "var b = 2;\n")
    git(repo, env, "add", "-A")
    git(repo, env, "commit", "-qm", "feat: change")
    git(repo, env, "switch", "-q", "-c", "release", "v1.0.0")
    result = port(repo, env, "v1.0.0", "fork")
    assert result.returncode == 0, result.stdout + result.stderr
    return subjects(repo, env, "v1.0.0..HEAD"), repo


def test_follow_port_without_comments_adds_no_strip_commit(tmp_path):
    ported, _ = port_single_change(tmp_path, "var a = 1;\n")
    assert ported == ["feat: change"]


def test_follow_port_strips_new_upstream_comments_after_the_cherry_pick(tmp_path):
    ported, repo = port_single_change(tmp_path, "// upstream comment\nvar a = 1;\n")
    assert ported == ["feat: change", strip.STRIP_SUBJECT]
    assert (repo / "mobile/lib/a.dart").read_text() == "var a = 1;\n"


def test_removes_only_the_flagged_import_directives():
    source = b"import 'a.dart';\nimport 'b.dart'\n    show B;\nimport 'c.dart';\n\nvoid f() {}\n"
    assert strip.remove_imports_at_lines(source, {2, 4}) == b"import 'a.dart';\n\nvoid f() {}\n"
