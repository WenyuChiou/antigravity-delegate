# Changelog

## [Unreleased]

## [0.1.8] - 2026-12-28

- `SKILL.md` is now about 2 KB instead of 10 KB. The text of the long version moved, unchanged, to `references/full-guide.md` (mirrored at the repo root like the scripts) and loads only when needed. Same scores as the long version on the maintainer's offline benchmark (1 task, 3 runs, stand-in CLI, one Claude model), at 46% lower cost per run. Not tested against the real CLI. The path without `CLAUDE_PLUGIN_ROOT`, the workspace limit, the no-git line and result file in the brief, and reading the full diff were added after that test.
- README: the PowerShell example uses `-BriefPath`. The former `-BriefFile` was rejected with exit `2`.
- Known limit: `--verify-file` expects a file with content, so it reports a failure for a file the task was meant to delete or empty.

## [0.1.7] - 2026-12-16

- Replace regex trailing-newline trimming (`-replace '(\r?\n)+$', ''`) in `scripts/run_agy.ps1` and `skills/antigravity-delegate/scripts/run_agy.ps1` with linear-time `.TrimEnd([char[]]@("`r", "`n"))` to avoid quadratic backtracking on logs with long blank-line runs.
- Add regression test `test_ps1_log_tail_50k_blank_lines_fast` in `tests/test_run_agy_ps1.py` verifying logs with 50,000 blank lines complete cleanly without backtracking stalls.
- Break the dense wrapper-summary paragraph in `SKILL.md` and `skills/antigravity-delegate/SKILL.md` into scannable bullet points while preserving all CLI flags, exit-code semantics, and compatibility notes.
- Ignore `.pytest_cache/` in `.gitignore` alongside `__pycache__/`.

## [0.1.6] - 2026-12-16

- Enforce `--verify-file` freshness in `scripts/run_agy.sh` and `scripts/run_agy.ps1` (plus their `skills/antigravity-delegate/scripts/` mirrors): snapshot each existing target's SHA-256 and high-resolution mtime before launching `agy`, and exit `3` (`stale pre-existing file`) if `agy` exits `0` without updating it.
- Guard `mktemp -d` allocation (`exit 2` on failure) and dereference symlinks (`stat -L`) in `run_agy.sh`, and fail closed (`exit 2`) when a pre-existing `--verify-file` cannot be fingerprinted in either wrapper.
- Add single- and multi-file freshness regression tests to `tests/test_run_agy.sh` and `tests/test_run_agy_ps1.py`.

## [0.1.5] - 2026-12-02

- Forward external `SIGINT`/`SIGTERM` in `scripts/run_agy.sh`'s Python timeout fallback (and mirrored `skills/antigravity-delegate/scripts/run_agy.sh`) to `kill_tree()`, close `p.stdout`, reap briefly, and exit `128 + signum` cleanly without leaving the `start_new_session=True` child process group orphaned.
- Add POSIX regression test `T48` in `tests/test_run_agy.sh` verifying external `SIGTERM` to the Python timeout supervisor terminates the grandchild and exits `143`.

## [0.1.4] - 2026-12-01

- Harden `scripts/run_agy.sh` (and mirrored `skills/antigravity-delegate/scripts/run_agy.sh`):
  - Normalize MSYS2/Git Bash `/c/...` brief and workspace paths via `cygpath -m` before embedding into prompt text and `--add-dir`.
  - Reject duplicate `--verify-sentinel` flags with exit `2`.
  - Resolve relative `--verify-file` paths against the granted workspace while keeping `set -f` active so glob characters remain literal.
  - Close `agy` child stdin (`</dev/null`), add `EXIT INT TERM` cleanup traps for status and scope temp files, and add portable timeout detection (`timeout` -> `gtimeout` -> Python `subprocess.run(..., timeout=SECS)` returning `124`).
  - Add opt-in `--scope-check` with repeatable `--allowed <path>` and `--expected <path>` invoking `RESEARCH_HUB_BIN` (`research-hub context check-scope`), failing closed (`exit 2`) if `--allowed` or the binary is missing and returning `exit 3` on post-run scope violation.
- Add PowerShell wrapper `scripts/run_agy.ps1` (mirrored byte-for-byte to `skills/antigravity-delegate/scripts/run_agy.ps1`) supporting both `run_agy.sh` CLI syntax and PowerShell named flags (`-BriefPath`, `-Workspace`, `-TimeoutSec`, `-VerifyFile`, `-VerifySentinel`, `-Model`, `-Effort`, `-ScopeCheck`, `-Allowed`, `-Expected`), with closed stdin, bounded process-tree timeout (`exit 124`), 10 MiB capped BOM-free UTF-8 log, auth/quota exit-4 classification, verify-file/sentinel checks, and `--scope-check`.
- Add GitHub Actions CI workflow `.github/workflows/test.yml` across `ubuntu-latest` and `windows-latest`.
- Extend `tests/test_run_agy.sh` (`T39+`), `tests/test_plugin_layout.py` (`run_agy.ps1` byte parity and `0.1.4`), and add `tests/test_run_agy_ps1.py` exercising both PowerShell wrapper copies on Windows PowerShell 5.1.

## [0.1.3] - 2026-10-25

- Add independent optional `--effort <level>` to both wrapper entrypoints;
  it works alone or with `--model`, without changing native defaults or
  global settings. The native CLI validates supported levels for each model.
- Report requested effort alongside model in completion, verification and
  auth/quota diagnostics; retain timeouts, transcript cap, permissions,
  output checks and failure propagation.
- Cover Argon model selection plus effort with a synthetic backend, including
  absent/malformed values, flag order, repeated flags and native failures.
  Real `agy` 1.4.7 metadata lists Argon; no generation or reliability claim
  is made for Argon.
- Publish the previously accepted model forwarding and compatibility changes
  below together with this patch; distinguish historical audit observations
  from the current release.

## Historical patch notes

### Proposed manifest `0.1.2`

- `run_agy.sh` accepts an optional `--model <id>` and passes it through as
  `agy --model <id>` (ids: `agy models`). Without it agy's own default model
  applies; the wrapper never picks one. A missing or flag-shaped value exits 2
  before agy runs, unknown flags still exit 2, and the status, verify-failure
  and auth/quota lines report `model=<id|default>`; exit 4 with `--model`
  adds a hint to retry without it before re-authenticating.
- Shell suite grows to 33 synthetic cases (T22-T27b cover forwarding, absence,
  missing value, flag-shaped value, mixing with the verify flags, and the
  exit-4 retry hint).

### Proposed manifest `0.1.1`

At the time of this proposal, the stable manifest remained `0.1.0`; no tag,
release, installation or marketplace publication was part of that patch.

- Keep the 10 MiB transcript cap while draining excess output, so verbose
  delegates can finish result writes and preserve their true exit status.
- Recognize current documented `authentication required` failures without
  reclassifying successful output; make auth hints storage-version-neutral.
- Add a capability-minimal Google-native root plugin marker alongside the
  existing Claude manifest, with offline schema/discovery checks.
- Distinguish July probe evidence from current JSON/auth/plugin documentation;
  retain mechanical-only scope, result-file verification, and legacy flags.
- Expand synthetic shell regression coverage to 21 cases.
