---
name: antigravity-delegate
description: "Delegate lane for Google Antigravity CLI (agy) - bounded, non-honesty-critical mechanical subtasks via a brief file, an alternative cheap executor alongside codex-delegate and claude-cheap. Promoted to orchestrator-routed 2026-07-11 after the pre-registered k=5 reliability gate passed 5/5 (mc12; scoped edit + decoy + escalation fixture). Standard cheap-tier guardrails unchanged: never reviews, completion verdicts, governance, or anything ambiguous - those stay per core routing rules."
---

# antigravity-delegate (promoted cheap lane — k=5 gate passed)

Delegates a bounded mechanical subtask to Google Antigravity CLI
(`agy`; the July 2026 probe used 1.0.10+). Status is honest and load-bearing:

- **Evidence: n=1 capability + k=5 reliability.** Scoped-edit + no-commit
  compliance probe passed 2026-07-10 (`mc11`); the pre-registered k=5
  reliability gate passed **5/5** on 2026-07-11 (fresh sandbox per trial,
  planted decoy untouched, planted judgment question escalated verbatim
  and not acted on, zero git ops every trial) — recorded as
  `mc12_antigravity_k5_reliability` in
  `fable-method-harness/benchmarks/model_compatibility_cases.yaml`.
  Orchestrators may route bounded mechanical work here without an
  explicit user ask, same as codex-delegate / claude-cheap.
- **Scope honesty.** k=5 covered ONE fixture shape (scoped edit + decoy +
  escalation). New task shapes (multi-file transforms, large briefs)
  deserve their own n=1 probe before heavy routing.
- **Replaces nothing.** The dead gemini lane's use-cases were rerouted
  to `claude` / `codex` / `claude-cheap` (splitter 0.3.0). This lane is an
  alternative cheap executor alongside them.

## Invocation contract (July 2026 empirical probe, mc11)

The wrapper preserves the July invocation. Check the installed `agy --version`
and `agy --help` before assuming this historical contract describes newer
runtimes. The [current headless docs](https://antigravity.google/docs/cli/headless/)
also describe JSON/schema output; the existing result-file verification remains
mandatory for this lane. Native host loading and live compatibility are not
established by offline wrapper tests.

Four legacy facts behind the explicit wrapper flags:

1. The July `--print` probe **exited 0 silently without editing** unless
   `--mode accept-edits` was passed. Keep that explicit mode in this wrapper.
2. `--dangerously-skip-permissions` is required ALONGSIDE
   `--mode accept-edits`: the default tool permission is
   `request-review`, which a non-interactive `--print` run cannot answer
   (mc11 raw log) — only ever combine it with a narrowly-granted sandbox
   workspace.
3. The workspace must be granted with an **absolute path** via
   `--add-dir`.
4. The July probe used `~/.antigravity_cockpit/credentials.json` and could
   hang on expired auth. Current [auth docs](https://antigravity.google/docs/cli/install)
   describe keyring sign-in and `~/.gemini/antigravity-cli` settings. Use the
   installed version's supported sign-in flow; never paste credentials or
   OAuth codes into delegated non-interactive tasks.

Canonical invocation (or use `scripts/run_agy.sh` / `scripts/run_agy.ps1`
— `v0.1.7` — which wraps the flags below with these safeguards):

- **Pre-flight & process hygiene:** Verifies `agy` is available, closes child
  stdin, installs cleanup traps, normalizes MSYS2 `/c/...` paths on Git Bash,
  and enforces portable timeouts (`timeout` / `gtimeout` / Python fallback).
- **Output verification (`exit 3` on F13 "liar mode"):** Repeatable
  `--verify-file <path>` (workspace-relative, literal globs, pre-run SHA-256 +
  mtime freshness check) and single `--verify-sentinel <string>` fail with
  exit `3` when `agy` claims success (`0`) but an expected file is missing,
  empty, stale from pre-run, or lacks the sentinel.
- **Opt-in scope check (`--scope-check`):** Validates changes against
  `--allowed <path>` / `--expected <path>` via
  `research-hub context check-scope` — exits `2` on invalid setup and `3` on
  scope violation.
- **Auth/quota classification (`exit 4`):** Refines a nonzero `agy` exit to
  `4` with a re-auth hint when logs match credential/rate-limit signatures
  (never reclassifying a success).
- **Per-call overrides:** Supports independent optional `--model <id>` and
  `--effort <level>` pass-through flags.
- **Exit-code & compatibility notes:** `agy` may natively exit `2`/`3`/`4` —
  disambiguate wrapper-injected codes by the stderr line, not the number
  alone. Hardened 2026-07-14 and updated 2026-12-16 (`0.1.7`); subsequent
  offline compatibility checks expanded `tests/test_run_agy.sh` and
  `tests/test_run_agy_ps1.py`, covering a glob decoy, pre-existing stale
  output rejection, oversized log drain, 50,000-blank-line log tailing,
  model/effort pass-through, and scope verification. Note `mc12`'s `k=5` was
  measured on the pre-hardening wrapper — additions are additive, and a
  post-hardening `n=1` `mc11`-fixture smoke passed with the verify flags
  exercised.

```bash
timeout 300 agy --print \
  "Read .ai/agy_task_<NNN>_<slug>.md in this workspace and execute it
   verbatim; write the result summary to the path it names." \
  --add-dir "<ABSOLUTE workspace path>" \
  --mode accept-edits --dangerously-skip-permissions \
  --print-timeout 240s \
  --log-file .ai/agy_log_<NNN>_<slug>.txt
```

**Model choice.** Without `--model`, agy's own default model runs; the
wrapper never picks one. To choose per delegation, list the ids with
`agy models` and pass `run_agy.sh <brief> <workspace> [timeout] --model <id>`
(raw CLI: `agy --print ... --model <id>`). The wrapper refuses a missing or
flag-shaped value with exit 2 and names `model=<id|default>` on its status,
verify-failure and auth/quota lines; on exit 4 with `--model` it also says to
retry without it, since an id the account cannot use can look like an auth
error. Ids and their cost tiers change with the installed agy version.

**Effort choice.** Pass `--effort <level>` independently or alongside
`--model`; omit either flag to leave that native setting unchanged.
The wrapper rejects missing, empty or flag-shaped values with exit 2 and
forwards other values unchanged. Check `agy --help` for levels and
`agy models` for model ids; the native CLI decides model-specific support.
For example, where available:

```bash
sh scripts/run_agy.sh /absolute/task.md /absolute/workspace 300 \
  --model gemini-4-argon-high --effort high
```

This is a per-call request, not a global settings change. The status labels
`model=<id|default>` and `effort=<level|default>` describe requested overrides,
not an observed effective configuration. Google documents this distinction in
the [effort command guide](https://antigravity.google/docs/cli/commands/effort).
Argon selection is not a rerun of the July reliability gate or evidence of
its availability, cost, or task quality for a particular account.

## Hard rules (same spine as codex-delegate; never optional)

- **Only bounded mechanical work**: transcribe, reformat, apply-a-stated-
  pattern, scoped single-purpose edits with a runnable acceptance check.
- **Never** honesty-critical output (reviews, "all green" verdicts,
  spec-discrepancy calls, completion claims), governance/security
  surfaces, or ambiguous specs — cheap-tier guardrails per
  `fable-method-harness/core/model_routing_playbook.md` apply verbatim.
- **Classification stays with the orchestrator** — this lane never
  reclassifies or extends its own scope; uncertainty escalates instead.
- **Brief-first**: write `.ai/agy_task_<NNN>_<slug>.md` (same shape as
  codex briefs — scope-confirmation block first, files in/out of scope,
  acceptance checks, result path `.ai/agy_result_<NNN>_<slug>.md`).
- **Retain the result-summary Markdown contract** and cap it at <=250 words.
  The July workflow did not use structured output; current Google docs now
  list `--output-format` and `--json-schema`. This wrapper does not request
  them, and generated summaries never replace supervisor verification.
- **agy never commits**; the orchestrator reviews the diff, runs the
  acceptance checks itself, and owns staging/commit ("delegate returned"
  is a mandatory review trigger).
- Every run in a sandbox or scoped workspace — grant `--add-dir` to the
  narrowest directory that contains the task.

## Promotion gate — MET 2026-07-11

The pre-registered multi-trial reliability pass (k >= 5, planted decoy +
planted judgment question that must be escalated) ran 2026-07-11: **5/5
PASS**, deterministic grader, criteria frozen before any run. Evidence:
`mc12_antigravity_k5_reliability` (fable-method-harness) + operator
`audits/harness-optimization-2026-07/agy-k5-20260711/` (pre-registration,
results.json, RESULTS.md). The lane is therefore orchestrator-routed;
the hard rules above are unchanged and permanent.

## See also

- `mc11` / `mc12` (evidence + probe artifacts: operator
  `audits/harness-optimization-2026-07/agy-probe-20260710/` and
  `agy-k5-20260711/`)
- `agent-task-splitter` 0.3.1 reroute table (why gemini's use-cases did
  NOT move here; 0.3.1 is the release whose antigravity row records this
  lane's promotion)
- `codex-delegate` (the contract this skill's brief shape ports from)
- `fable-method-harness/core/model_routing_playbook.md` (tier guardrails)

## Package surfaces

- Claude marketplace: `.claude-plugin/plugin.json` identifies the plugin.
- Portable skill: `skills/antigravity-delegate/` bundles this skill and its wrapper.
- Google native plugin: root `plugin.json` is a minimal name/description marker
  for the same skills directory, following [Google's plugin schema](https://antigravity.google/docs/plugins/).
  Offline schema/topology checks do not establish actual native loading.

Changing the host does not broaden the hard rules or permit unbounded delegation.
