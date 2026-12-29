---
name: antigravity-delegate
description: Hand a small, bounded mechanical edit (apply given text, reformat, one stated pattern) to Google Antigravity CLI (agy), then check the result. Use when the user says "用 agy" or "antigravity", or when Codex is out of quota. Never for reviews, verdicts, governance, security, or ambiguous work.
---
# antigravity-delegate

You plan, scope and accept. agy only edits; it never commits.

1. Write the brief to `.ai/agy_task_<slug>.md`: goal, files in scope, files not to touch, a runnable acceptance check, "run no git commands", and a result file `.ai/agy_result_<slug>.md` where agy writes a one-line status and a short summary, or its question if anything is unclear, and then stops.
2. Run it with absolute paths, one `--verify-file` per file that must change:
   `bash "${CLAUDE_PLUGIN_ROOT}/scripts/run_agy.sh" <brief> <workspace> 300 --verify-file <path in workspace>`
   Where `CLAUDE_PLUGIN_ROOT` is not set (plain skill or `agy plugin install`), use `<skill folder>/scripts/run_agy.sh`; with PowerShell only, `run_agy.ps1` beside it. `<workspace>` is the narrowest folder that holds the task, never a home or drive root or a folder with secrets.
   Raw form: `agy --print "<prompt>" --add-dir "<workspace>" --mode accept-edits --dangerously-skip-permissions --print-timeout 240s </dev/null`
   Exit 3: it claimed success but a file is missing or unchanged. Exit 4: sign-in or quota, so do the work yourself and say so. Even a tiny edit takes about 90 seconds.
3. Accept it yourself. "DONE" from agy is not evidence. Compare `git status --short` and `git diff --stat` with the scope, confirm every file that had to change did, read the result file and the full diff including new files, check the values (dates, numbers, names) against the original, run the acceptance check, and fix or revert what is wrong.
4. Tell the user what agy got wrong and what you fixed.

More detail (all flags, exit codes, model and effort, evidence): [references/full-guide.md](references/full-guide.md).
