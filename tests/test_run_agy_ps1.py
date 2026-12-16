import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
WRAPPERS = [
    ROOT / "scripts" / "run_agy.ps1",
    ROOT / "skills" / "antigravity-delegate" / "scripts" / "run_agy.ps1",
]
PS_EXE = shutil.which("powershell.exe") or shutil.which("powershell")

pytestmark = pytest.mark.skipif(
    sys.platform != "win32" or not PS_EXE,
    reason="Windows PowerShell 5.1 required",
)


def _write_cmd_shim(tmp_path: Path, name: str, script_path: Path) -> Path:
    cmd_path = tmp_path / f"{name}.cmd"
    cmd_path.write_text(
        f'@echo off\r\n"{sys.executable}" "{script_path}" %*\r\n',
        encoding="ascii",
    )
    return cmd_path


@pytest.fixture
def harness(tmp_path: Path):
    ws = tmp_path / "ws"
    ws.mkdir()
    brief = tmp_path / "agy_task.md"
    brief.write_text("# task\n", encoding="utf-8")

    agy_py = tmp_path / "agy_stub.py"
    agy_py.write_text(
        r'''
import json
import os
import subprocess
import sys
import time
from pathlib import Path

mode = os.environ.get("STUB_MODE", "ok")
out_path = os.environ.get("STUB_OUT", "")
args_path = os.environ.get("STUB_ARGS", "")
stdin_path = os.environ.get("STUB_STDIN", "")
child_pid_path = os.environ.get("STUB_CHILD_PID", "")

if mode == "ok":
    print("DONE")
    sys.exit(0)
elif mode == "ok_write":
    print("DONE")
    Path(out_path).write_text("result body SENTINEL-OK\n", encoding="utf-8")
    sys.exit(0)
elif mode == "ok_empty":
    print("DONE")
    Path(out_path).write_text("", encoding="utf-8")
    sys.exit(0)
elif mode == "ok_nosent":
    print("DONE")
    Path(out_path).write_text("result body no marker\n", encoding="utf-8")
    sys.exit(0)
elif mode == "ok_quota_in_log":
    print("task mentions quota exceeded on purpose")
    Path(out_path).write_text("result SENTINEL-OK\n", encoding="utf-8")
    sys.exit(0)
elif mode == "oversized_write":
    sys.stdout.buffer.write(b"A" * (12 * 1024 * 1024))
    sys.stdout.buffer.flush()
    Path(out_path).write_text("result SENTINEL-OK\n", encoding="utf-8")
    sys.exit(0)
elif mode == "oversized_fail":
    sys.stdout.buffer.write(b"B" * (12 * 1024 * 1024))
    sys.stdout.buffer.flush()
    sys.exit(7)
elif mode == "auth_fail":
    print("Error: IneligibleTierError - credential rejected", file=sys.stderr)
    sys.exit(1)
elif mode == "record_args":
    Path(args_path).write_text(json.dumps(sys.argv[1:]), encoding="utf-8")
    print("DONE")
    sys.exit(0)
elif mode == "capture_stdin":
    data = sys.stdin.read()
    Path(stdin_path).write_text(data, encoding="utf-8")
    print("DONE")
    sys.exit(0)
elif mode == "sleep_tree":
    child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(120)"])
    Path(child_pid_path).write_text(str(child.pid), encoding="ascii")
    time.sleep(120)
    sys.exit(0)
elif mode == "orphan_stdout_hold":
    # Spawn a descendant that inherits stdout/stderr and sleeps 120s,
    # then exit 0 immediately from the parent wrapper.
    child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(120)"])
    Path(child_pid_path).write_text(str(child.pid), encoding="ascii")
    sys.exit(0)
elif mode == "many_blank_lines":
    sys.stdout.write("HEAD\r\n" + ("\r\n" * 50000) + "DONE\r\n" + ("\r\n" * 50000))
    sys.stdout.flush()
    sys.exit(0)
else:
    sys.exit(99)
''',
        encoding="utf-8",
    )

    rh_py = tmp_path / "rh_stub.py"
    rh_py.write_text(
        r'''
import json
import os
import sys
from pathlib import Path

args_log = Path(os.environ["RH_ARGS"])
existing = args_log.read_text(encoding="utf-8") if args_log.exists() else ""
args_log.write_text(existing + json.dumps(sys.argv[1:]) + "\n", encoding="utf-8")

argv = sys.argv[1:]
if "--write-snapshot" in argv:
    idx = argv.index("--write-snapshot")
    snap = Path(argv[idx + 1])
    snap.write_text('{"files": 0}\n', encoding="utf-8")
    sys.exit(0)

sys.exit(int(os.environ.get("RH_CHECK_EXIT", "0")))
''',
        encoding="utf-8",
    )

    agy_cmd = _write_cmd_shim(tmp_path, "agy_stub", agy_py)
    rh_cmd = _write_cmd_shim(tmp_path, "rh_stub", rh_py)

    return {
        "tmp": tmp_path,
        "ws": ws,
        "brief": brief,
        "out": tmp_path / "out.md",
        "args": tmp_path / "agy_args.json",
        "stdin": tmp_path / "stdin.txt",
        "rh_args": tmp_path / "rh_args.jsonl",
        "child_pid": tmp_path / "child.pid",
        "agy_cmd": agy_cmd,
        "rh_cmd": rh_cmd,
    }


def _run_ps1(
    wrapper: Path,
    cli_args: list[str],
    harness: dict,
    *,
    env_extra: dict[str, str] | None = None,
    cwd: Path | None = None,
    stdin_text: str | None = None,
) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    env.update(
        {
            "AGY_BIN": str(harness["agy_cmd"]),
            "RESEARCH_HUB_BIN": str(harness["rh_cmd"]),
            "STUB_OUT": str(harness["out"]),
            "STUB_ARGS": str(harness["args"]),
            "STUB_STDIN": str(harness["stdin"]),
            "STUB_CHILD_PID": str(harness["child_pid"]),
            "RH_ARGS": str(harness["rh_args"]),
        }
    )
    if env_extra:
        env.update(env_extra)
    return subprocess.run(
        [
            PS_EXE,
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(wrapper),
            *cli_args,
        ],
        cwd=str(cwd or harness["tmp"]),
        env=env,
        input=stdin_text,
        capture_output=True,
        text=True,
        timeout=90,
    )


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_sh_style_syntax_and_utf8_nobom_log(wrapper: Path, harness: dict):
    res = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            str(harness["out"]),
            "--verify-sentinel",
            "SENTINEL-OK",
            "--model",
            "gemini-4-argon-high",
            "--effort",
            "high",
        ],
        harness,
        env_extra={"STUB_MODE": "ok_write"},
    )
    assert res.returncode == 0, res.stderr + res.stdout
    log_path = harness["tmp"] / "agy_task_log.txt"
    raw = log_path.read_bytes()
    assert not raw.startswith(b"\xef\xbb\xbf")
    assert "DONE" in raw.decode("utf-8")

    # Verify argument pass-through via record_args
    res2 = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--model",
            "gemini-4-argon-high",
            "--effort",
            "high",
        ],
        harness,
        env_extra={"STUB_MODE": "record_args"},
    )
    assert res2.returncode == 0, res2.stderr
    recorded = json.loads(harness["args"].read_text(encoding="utf-8"))
    assert recorded[recorded.index("--add-dir") + 1] == str(harness["ws"])
    assert recorded[recorded.index("--model") + 1] == "gemini-4-argon-high"
    assert recorded[recorded.index("--effort") + 1] == "high"


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_named_flags_syntax(wrapper: Path, harness: dict):
    res = _run_ps1(
        wrapper,
        [
            "-BriefPath",
            str(harness["brief"]),
            "-Workspace",
            str(harness["ws"]),
            "-TimeoutSec",
            "60",
            "-VerifyFile",
            str(harness["out"]),
            "-VerifySentinel",
            "SENTINEL-OK",
            "-Model",
            "claude-sonnet-5-5-low",
            "-Effort",
            "medium",
            "-ScopeCheck",
            "-Allowed",
            "a.md",
            "-Expected",
            "out.md",
        ],
        harness,
        env_extra={"STUB_MODE": "ok_write", "RH_CHECK_EXIT": "0"},
    )
    assert res.returncode == 0, res.stderr + res.stdout
    rh_calls = [
        json.loads(line)
        for line in harness["rh_args"].read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]
    assert len(rh_calls) == 2
    assert "--write-snapshot" in rh_calls[0]
    assert "--no-compile" in rh_calls[1]
    assert "a.md" in rh_calls[1]
    assert "out.md" in rh_calls[1]


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_duplicate_verify_sentinel_rejected(wrapper: Path, harness: dict):
    res = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-sentinel",
            "A",
            "--verify-sentinel",
            "B",
        ],
        harness,
        env_extra={"STUB_MODE": "record_args"},
    )
    assert res.returncode == 2
    assert not harness["args"].exists()


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_relative_verify_file_and_literal_glob(wrapper: Path, harness: dict):
    other_cwd = harness["tmp"] / "other_cwd"
    other_cwd.mkdir()
    (other_cwd / "rel_only_in_cwd.md").write_text("decoy SENTINEL-OK\n", encoding="utf-8")

    # Relative path only in cwd (not in workspace) -> exit 3
    res_decoy = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            "rel_only_in_cwd.md",
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "ok"},
        cwd=other_cwd,
    )
    assert res_decoy.returncode == 3

    # Relative path written inside workspace -> exit 0 from another cwd
    ws_out = harness["ws"] / "rel_in_ws.md"
    res_ws = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            "rel_in_ws.md",
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "ok_write", "STUB_OUT": str(ws_out)},
        cwd=other_cwd,
    )
    assert res_ws.returncode == 0, res_ws.stderr

    # Glob-shaped verify-file inside workspace with matching decoy -> literal -> exit 3
    (harness["ws"] / "agy_result_001.md").write_text("decoy SENTINEL-OK\n", encoding="utf-8")
    res_glob = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            "agy_result_*.md",
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "ok"},
    )
    assert res_glob.returncode == 3


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_closed_stdin(wrapper: Path, harness: dict):
    res = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60"],
        harness,
        env_extra={"STUB_MODE": "capture_stdin"},
        stdin_text="SHOULD_NOT_REACH_AGY\n",
    )
    assert res.returncode == 0, res.stderr
    assert harness["stdin"].read_text(encoding="utf-8") == ""


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_oversized_log_capped_and_exit_preserved(wrapper: Path, harness: dict):
    log_path = harness["tmp"] / "agy_task_log.txt"

    res_ok = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            str(harness["out"]),
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "oversized_write"},
    )
    assert res_ok.returncode == 0, res_ok.stderr
    assert log_path.stat().st_size == 10485760
    assert not log_path.read_bytes().startswith(b"\xef\xbb\xbf")

    res_fail = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60"],
        harness,
        env_extra={"STUB_MODE": "oversized_fail"},
    )
    assert res_fail.returncode == 7
    assert log_path.stat().st_size == 10485760


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_auth_classification_and_fail_safe(wrapper: Path, harness: dict):
    res_auth = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60", "--model", "some-id"],
        harness,
        env_extra={"STUB_MODE": "auth_fail"},
    )
    assert res_auth.returncode == 4
    assert "AUTH/QUOTA" in res_auth.stderr
    assert "retry without --model" in res_auth.stderr

    res_ok = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60", "--verify-file", str(harness["out"])],
        harness,
        env_extra={"STUB_MODE": "ok_quota_in_log"},
    )
    assert res_ok.returncode == 0


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_scope_check_variants(wrapper: Path, harness: dict):
    # Missing --allowed -> exit 2, agy not run
    res_no_allowed = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60", "--scope-check"],
        harness,
        env_extra={"STUB_MODE": "record_args"},
    )
    assert res_no_allowed.returncode == 2
    assert not harness["args"].exists()

    # Missing RESEARCH_HUB_BIN -> exit 2, agy not run
    res_no_bin = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60", "--scope-check", "--allowed", "a.md"],
        harness,
        env_extra={
            "STUB_MODE": "record_args",
            "RESEARCH_HUB_BIN": str(harness["tmp"] / "missing-rh.cmd"),
        },
    )
    assert res_no_bin.returncode == 2
    assert not harness["args"].exists()

    # Git repo pass -> exit 0, snapshot outside ws, --baseline-commit passed
    subprocess.run(["git", "-C", str(harness["ws"]), "init"], check=True, capture_output=True)
    subprocess.run(["git", "-C", str(harness["ws"]), "config", "user.email", "t@e.com"], check=True, capture_output=True)
    subprocess.run(["git", "-C", str(harness["ws"]), "config", "user.name", "Test"], check=True, capture_output=True)
    (harness["ws"] / "a.md").write_text("init\n", encoding="utf-8")
    subprocess.run(["git", "-C", str(harness["ws"]), "add", "a.md"], check=True, capture_output=True)
    subprocess.run(["git", "-C", str(harness["ws"]), "commit", "-m", "init"], check=True, capture_output=True)
    head_sha = subprocess.run(
        ["git", "-C", str(harness["ws"]), "rev-parse", "--verify", "HEAD"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout.strip()

    res_pass = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--scope-check",
            "--allowed",
            "a.md",
            "--allowed",
            "b.md",
            "--expected",
            "out.md",
        ],
        harness,
        env_extra={"STUB_MODE": "ok", "RH_CHECK_EXIT": "0"},
    )
    assert res_pass.returncode == 0, res_pass.stderr + res_pass.stdout
    rh_calls = [
        json.loads(line)
        for line in harness["rh_args"].read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]
    snap_path = Path(rh_calls[0][rh_calls[0].index("--write-snapshot") + 1]).resolve()
    assert harness["ws"].resolve() not in snap_path.parents
    assert rh_calls[1][rh_calls[1].index("--baseline-commit") + 1] == head_sha
    assert "--no-compile" in rh_calls[1]

    # Failing scope check -> exit 3 with SCOPE CHECK FAILED on stderr
    res_fail = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60", "--scope-check", "--allowed", "a.md"],
        harness,
        env_extra={"STUB_MODE": "ok", "RH_CHECK_EXIT": "1"},
    )
    assert res_fail.returncode == 3
    assert "run_agy: SCOPE CHECK FAILED (exit 3)" in res_fail.stderr


def test_ps1_timeout_kills_process_tree(harness: dict):
    res = _run_ps1(
        WRAPPERS[0],
        [str(harness["brief"]), str(harness["ws"]), "31"],
        harness,
        env_extra={"STUB_MODE": "sleep_tree"},
    )
    assert res.returncode == 124, res.stderr + res.stdout
    child_pid = int(harness["child_pid"].read_text(encoding="ascii").strip())
    # Give Windows a brief moment to reap terminated child handle
    time.sleep(0.5)
    probe = subprocess.run(
        ["tasklist", "/FI", f"PID eq {child_pid}", "/NH"],
        capture_output=True,
        text=True,
    )
    assert str(child_pid) not in probe.stdout


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_cmd_in_dir_with_spaces(wrapper: Path, harness: dict):
    spaced_dir = harness["tmp"] / "dir with spaces"
    spaced_dir.mkdir(exist_ok=True)
    agy_py = harness["tmp"] / "agy_stub.py"
    spaced_cmd = spaced_dir / "agy with spaces.cmd"
    spaced_cmd.write_text(
        f'@echo off\r\n"{sys.executable}" "{agy_py}" %*\r\n',
        encoding="ascii",
    )
    res = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            str(harness["out"]),
            "--verify-sentinel",
            "SENTINEL-OK",
            "--effort",
            "high; literal value",
        ],
        harness,
        env_extra={"AGY_BIN": str(spaced_cmd), "STUB_MODE": "ok_write"},
    )
    assert res.returncode == 0, res.stderr + res.stdout


def test_ps1_orphan_descendant_holding_stdout_times_out(harness: dict):
    res = _run_ps1(
        WRAPPERS[0],
        [str(harness["brief"]), str(harness["ws"]), "31"],
        harness,
        env_extra={"STUB_MODE": "orphan_stdout_hold"},
    )
    assert res.returncode == 124, res.stderr + res.stdout
    child_pid = int(harness["child_pid"].read_text(encoding="ascii").strip())
    time.sleep(0.5)
    probe = subprocess.run(
        ["tasklist", "/FI", f"PID eq {child_pid}", "/NH"],
        capture_output=True,
        text=True,
    )
    assert str(child_pid) not in probe.stdout


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_verify_file_freshness_rejects_stale_and_allows_rewrite(wrapper: Path, harness: dict):
    # Pre-existing file already containing SENTINEL-OK + STUB_MODE=ok -> exit 3 + stale stderr
    harness["out"].write_text("result body SENTINEL-OK\n", encoding="utf-8")
    res_stale = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            str(harness["out"]),
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "ok"},
    )
    assert res_stale.returncode == 3
    assert "stale pre-existing file" in res_stale.stderr

    # Pre-existing file + STUB_MODE=ok_write (new content within same second) -> exit 0
    harness["out"].write_text("prior run SENTINEL-OK\n", encoding="utf-8")
    res_fresh_diff = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            str(harness["out"]),
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "ok_write"},
    )
    assert res_fresh_diff.returncode == 0, res_fresh_diff.stderr + res_fresh_diff.stdout

    # Pre-existing file + STUB_MODE=ok_write (identical bytes rewritten within same second) -> exit 0
    harness["out"].write_text("result body SENTINEL-OK\n", encoding="utf-8")
    res_fresh_same = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            str(harness["out"]),
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "ok_write"},
    )
    assert res_fresh_same.returncode == 0, res_fresh_same.stderr + res_fresh_same.stdout
    assert "DONE" in res_fresh_same.stdout.splitlines()

    # Multi --verify-file: file 1 freshly written, file 2 pre-existing untouched stale -> exit 3
    if harness["out"].exists():
        harness["out"].unlink()
    second_stale = harness["tmp"] / "second_stale.md"
    second_stale.write_text("result body SENTINEL-OK\n", encoding="utf-8")
    res_multi = _run_ps1(
        wrapper,
        [
            str(harness["brief"]),
            str(harness["ws"]),
            "60",
            "--verify-file",
            str(harness["out"]),
            "--verify-file",
            str(second_stale),
            "--verify-sentinel",
            "SENTINEL-OK",
        ],
        harness,
        env_extra={"STUB_MODE": "ok_write"},
    )
    assert res_multi.returncode == 3
    assert "stale pre-existing file" in res_multi.stderr
    assert "second_stale.md" in res_multi.stderr


@pytest.mark.parametrize("wrapper", WRAPPERS, ids=["scripts", "skill"])
def test_ps1_log_tail_50k_blank_lines_fast(wrapper: Path, harness: dict):
    # Warm baseline run so PowerShell + Add-Type startup overhead is separated
    # from the O(n) TrimEnd log-tailing cost on 50,000 blank lines.
    t_base0 = time.perf_counter()
    base = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60"],
        harness,
        env_extra={"STUB_MODE": "ok"},
    )
    baseline_elapsed = time.perf_counter() - t_base0
    assert base.returncode == 0, base.stderr + base.stdout

    t0 = time.perf_counter()
    res = _run_ps1(
        wrapper,
        [str(harness["brief"]), str(harness["ws"]), "60"],
        harness,
        env_extra={"STUB_MODE": "many_blank_lines"},
    )
    elapsed = time.perf_counter() - t0
    assert res.returncode == 0, res.stderr + res.stdout
    assert "DONE" in res.stdout.splitlines()
    # Overhead over baseline (and standalone log-tailing) must be well under 2s
    assert (elapsed - baseline_elapsed) < 2.0, (
        f"50k blank lines took {elapsed:.3f}s (baseline {baseline_elapsed:.3f}s)"
    )
