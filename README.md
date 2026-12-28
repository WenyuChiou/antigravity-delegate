# antigravity-delegate

[![Test](https://github.com/WenyuChiou/antigravity-delegate/actions/workflows/test.yml/badge.svg)](https://github.com/WenyuChiou/antigravity-delegate/actions/workflows/test.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

> [繁體中文](README.zh-TW.md) · [Compatibility notes](COMPATIBILITY.md)

Delegate bounded, non-honesty-critical mechanical coding subtasks to **Google Antigravity CLI (`agy`)** via a brief file — keeping planning, review, and final acceptance in your primary agent.

Part of [ai-research-skills](https://github.com/WenyuChiou/ai-research-skills) (`v0.1.7`).

---

## When to use (and when not to)

| Good fit | Keep in your primary agent |
|---|---|
| Multi-file boilerplate or repetitive transforms | Architecture and design decisions |
| Reformatting, scaffolding tests, mechanical edits | Code review, security audits, completion verdicts |
| Self-contained tasks with a runnable check | Ambiguous specs or tasks requiring judgment |

> **Core rule:** Wrapper success (`exit 0`) is never final acceptance — always inspect the diff and run tests before accepting changes.

---

## Quick install

```bash
claude plugin marketplace add WenyuChiou/ai-research-skills
claude plugin install antigravity-delegate@ai-research-skills --scope user
```

**Prerequisite:** `agy` CLI installed and signed in (`agy --version`).

| Client | How to load |
|---|---|
| **Claude Code** | Install via `ai-research-skills` marketplace above |
| **Google Antigravity** | `agy plugin install <path-to-clone>` (or `.agents/plugins/`), or copy `skills/antigravity-delegate/` to `~/.agents/skills/` (App/CLI) / `~/.gemini/config/skills/` (IDE) |
| **Codex CLI / Gemini CLI / Cursor** | Copy `skills/antigravity-delegate/` (`SKILL.md`, `scripts/`, `references/`) into workspace `.agents/skills/` or your host's skills directory |

<details>
<summary>Alternative installation: portable skill or Google-native marker</summary>

- **Portable skill:** Copy `skills/antigravity-delegate/` (keeping `SKILL.md`, `scripts/` and `references/` together) into your host's skills directory.
- **Native plugin marker:** Root `plugin.json` plus `skills/*/SKILL.md` follows the minimal Google Antigravity plugin layout (no hooks, MCP servers, or extra permissions).

</details>

---

## How it works & usage

1. Write a clear task brief naming allowed files, constraints, and the expected output file.
2. Run the synchronous wrapper (`scripts/run_agy.sh` on Bash/macOS/Linux, or `scripts/run_agy.ps1` on Windows PowerShell).
3. Review the workspace diff, run tests, and accept or reject the changes in your primary session.

```bash
# Bash (macOS / Linux / Git Bash)
sh scripts/run_agy.sh /abs/path/task.md /abs/path/workspace 300 \
  --verify-file result.md --scope-check --allowed src/target.py
```

```powershell
# Windows PowerShell 5.1+ (powershell or pwsh)
powershell -File scripts/run_agy.ps1 -BriefPath C:\abs\path\task.md -Workspace C:\abs\path\workspace -Timeout 300 `
  -VerifyFile result.md -ScopeCheck -Allowed src/target.py
```

On Windows PowerShell 5.1, ensure your execution policy allows running local `.ps1` scripts (see Microsoft's [`about_scripts`](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_scripts?view=powershell-5.1)).

Optional per-call overrides (omitted flags keep native `agy` settings untouched):

```bash
sh scripts/run_agy.sh /abs/path/task.md /abs/path/workspace 300 --model <id> --effort <level>
```

Check available IDs and effort levels on your machine with `agy models` and `agy --help`.

---

## How it compares to sibling lanes

| Lane | Backing CLI | Best suited for |
|---|---|---|
| **`antigravity-delegate`** | Google Antigravity (`agy`) | Mechanical subtasks executed via Google Antigravity CLI with output & scope guards |
| [`codex-delegate`](https://github.com/WenyuChiou/codex-delegate) | OpenAI Codex (`codex`) | Mechanical coding/refactors via Codex synchronous wrappers + `result.json` |
| Native subagents (`/swarm`, `Agent`) | Same host session | Parallel investigation or isolated worktree tasks inside Claude Code / Antigravity IDE |

---

## Wrapper safeguards & tests

- **Bounded timeout & signal cleanup:** Enforces wall-clock deadline (`TIMEOUT`), kills orphaned child process groups (`SIGKILL` / Windows Job Object), and caps logs at 10 MiB.
- **Result contract (`--verify-file` / `--verify-sentinel`):** Exits with code `3` if `agy` claims completion when a named output file is missing, empty, stale from pre-run, or missing the sentinel.
- **Opt-in scope check (`--scope-check`):** Verifies changes stayed inside `--allowed` / `--expected` paths via `research-hub context check-scope`.
- **Auth/quota classification:** Refines nonzero CLI failures matching credential/quota errors to exit `4` with a re-auth hint (successful runs are never reclassified).

Run the offline verification suites:

```bash
python -m pytest -q
sh tests/test_run_agy.sh
```

<details>
<summary>Verification provenance, exit codes & July 2026 CLI contract notes (v0.1.7)</summary>

- **Historical probe (`mc11` / `mc12`):** The pre-hardening July 2026 probe (`agy 1.0.10+`) passed a 5/5 pre-registered reliability gate (`k=5`, scoped edit + untouched decoy + explicit question escalation, zero git ops) recorded in [`fable-method-harness`](https://github.com/WenyuChiou/fable-method-harness).
- **Explicit flags kept by wrappers:** The July probe observed bare `--print` exiting silently without editing unless `--mode accept-edits` and `--dangerously-skip-permissions` were combined inside an explicitly granted `--add-dir` workspace.
- **Exit-code note:** `agy` may natively exit `2`, `3`, or `4` — distinguish wrapper-injected errors via the emitted stderr prefix rather than the exit number alone.
- See [COMPATIBILITY.md](COMPATIBILITY.md) for current Google CLI docs comparison, `--model` / `--effort` pass-through details, and v0.1.4–v0.1.7 changes.

</details>

## License

MIT
