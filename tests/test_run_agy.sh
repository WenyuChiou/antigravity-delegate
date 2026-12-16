#!/bin/sh
# Regression suite for scripts/run_agy.sh — hardening round 2026-07-14.
# Runs against the ACTUAL deployed shell (git-bash/MSYS on this machine).
# Uses a stub agy binary (AGY_BIN override) so no real quota is spent.
#
# Falsifiability note (rule: every new test must fail pre-fix): the
# pre-hardening wrapper (e48a6bc..4bf63b7) had no flag parsing — with a
# timeout positional present, `--verify-file ...` args were SILENTLY
# IGNORED (verified 2026-07-14: old script ran agy and returned agy's
# code, never 3); without one, the flag landed in $3 and failed the
# integer check (exit 2). Exit codes 3/4 did not exist. T5-T13 therefore
# FAIL on the pre-fix script by construction, either way.
#
# Run:  sh tests/test_run_agy.sh
# Exit code = number of failures (0 = all pass).
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
WRAPPER="${WRAPPER_UNDER_TEST:-$HERE/../scripts/run_agy.sh}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

WS="$TMP/ws"; mkdir -p "$WS"
BRIEF="$TMP/agy_task.md"; printf '# task\n' > "$BRIEF"

# --- stub agy: behavior driven by STUB_MODE env -----------------------
STUB="$TMP/agy_stub"
cat > "$STUB" <<'EOF'
#!/bin/sh
case "${STUB_MODE:-ok}" in
  ok)          echo "DONE"; exit 0 ;;
  ok_write)    echo "DONE"; printf 'result body SENTINEL-OK\n' > "$STUB_OUT"; exit 0 ;;
  ok_empty)    echo "DONE"; : > "$STUB_OUT"; exit 0 ;;
  ok_nosent)   echo "DONE"; printf 'result body no marker\n' > "$STUB_OUT"; exit 0 ;;
  ok_quota_in_log) echo "task mentions quota exceeded on purpose"; printf 'result SENTINEL-OK\n' > "$STUB_OUT"; exit 0 ;;
  oversized_write)
    set -e
    dd if=/dev/zero bs=1024 count=12288 2>/dev/null
    printf 'result SENTINEL-OK\n' > "$STUB_OUT"
    exit 0 ;;
  oversized_fail)
    set -e
    dd if=/dev/zero bs=1024 count=12288 2>/dev/null
    exit 7 ;;
  auth_required) echo "Error: authentication required" >&2; exit 1 ;;
  record_args) printf '%s\n' "$@" > "$STUB_ARGS"; echo "DONE"; exit 0 ;;
  record_write) printf '%s\n' "$@" > "$STUB_ARGS"; printf 'result body SENTINEL-OK\n' > "$STUB_OUT"; echo "DONE"; exit 0 ;;
  effort_fail) printf '%s\n' "$@" > "$STUB_ARGS"; echo "model does not support requested reasoning effort" >&2; exit 7 ;;
  auth_fail)   echo "Error: IneligibleTierError - credential rejected" >&2; exit 1 ;;
  generic_fail) echo "Error: something unrelated broke" >&2; exit 1 ;;
  capture_stdin) cat > "$STUB_STDIN"; echo "DONE"; exit 0 ;;
  spawn_orphan_sleep)
    sleep 90 &
    echo "$!" > "$STUB_ORPHAN_PID"
    echo "LEADER_EXITED"
    exit 0 ;;
  spawn_child_wait)
    sleep 30 &
    echo "$!" > "$STUB_ORPHAN_PID"
    wait
    ;;
esac
EOF
chmod +x "$STUB"
export AGY_BIN="$STUB"

FAILS=0
t() { # t <name> <expected-exit> <actual-exit>
  if [ "$2" -eq "$3" ]; then echo "PASS $1 (exit $3)"
  else echo "FAIL $1 — expected exit $2, got $3"; FAILS=$((FAILS+1)); fi
}

OUT="$TMP/out.md"
export STUB_OUT="$OUT"

# T1 usage: no args
sh "$WRAPPER" >/dev/null 2>&1; t T1_no_args 2 $?
# T2 relative brief path
sh "$WRAPPER" rel.md "$WS" >/dev/null 2>&1; t T2_relative_brief 2 $?
# T3 bad timeout
sh "$WRAPPER" "$BRIEF" "$WS" 10 >/dev/null 2>&1; t T3_bad_timeout 2 $?
# T4 missing binary
AGY_BIN="$TMP/definitely-not-a-binary" sh "$WRAPPER" "$BRIEF" "$WS" >/dev/null 2>&1; t T4_missing_agy 2 $?
# T5 verify-file written + sentinel present -> 0
rm -f "$OUT"; STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1; t T5_verify_pass 0 $?
# T6 verify-file never created -> 3
rm -f "$OUT"; STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" >/dev/null 2>&1; t T6_verify_missing 3 $?
# T7 verify-file empty -> 3
rm -f "$OUT"; STUB_MODE=ok_empty sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" >/dev/null 2>&1; t T7_verify_empty 3 $?
# T8 sentinel absent -> 3
rm -f "$OUT"; STUB_MODE=ok_nosent sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1; t T8_sentinel_absent 3 $?
# T9 auth signature on nonzero exit -> 4
STUB_MODE=auth_fail sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1; t T9_auth_classified 4 $?
# T10 generic nonzero exit passes through -> 1
STUB_MODE=generic_fail sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1; t T10_generic_passthrough 1 $?
# T11 fail-safe: 'quota' in a SUCCESSFUL run's log is never reclassified -> 0
rm -f "$OUT"; STUB_MODE=ok_quota_in_log sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" >/dev/null 2>&1; t T11_success_never_reclassified 0 $?
# T12 backward compat: plain positional call, no flags -> 0
STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1; t T12_backward_compat 0 $?
# T13 unknown flag -> 2
STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$WS" 60 --frobnicate x >/dev/null 2>&1; t T13_unknown_flag 2 $?
# T14 glob-decoy: a glob-SHAPED verify path must be treated literally.
# Pre-set-f, "agy_result_*.md" expanded against cwd decoys and the guard
# could fabricate a PASS (reviewer-caught). Decoy contains the sentinel;
# the literal filename never exists -> must be exit 3, not 0.
GLOBDIR="$TMP/globdir"; mkdir -p "$GLOBDIR"
printf 'decoy SENTINEL-OK\n' > "$GLOBDIR/agy_result_001.md"
( cd "$GLOBDIR" && STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "agy_result_*.md" --verify-sentinel "SENTINEL-OK" ) >/dev/null 2>&1
t T14_glob_treated_literally 3 $?
# T15 flags WITHOUT the timeout positional -> 0
rm -f "$OUT"; STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" --verify-file "$OUT" --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1; t T15_flags_no_timeout 0 $?
# T16 two verify files, second missing -> 3
rm -f "$OUT" "$TMP/second.md"; STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-file "$TMP/second.md" >/dev/null 2>&1; t T16_second_file_missing 3 $?
# T17 verify path containing a space -> 0
SPACED="$TMP/out with space.md"
rm -f "$SPACED"; STUB_OUT="$SPACED" STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$SPACED" --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1; t T17_spaced_path 0 $?

# T18-20: capping the transcript must not close the producer pipe early.
# A delegate may still need to write its result or return its real exit code
# after logging >10 MiB. The previous `head`-only pipeline sends SIGPIPE.
rm -f "$OUT"
STUB_MODE=oversized_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1
t T18_oversized_success_finishes 0 $?
LOG="${BRIEF%.md}_log.txt"
t T19_log_stays_capped 10485760 "$(wc -c < "$LOG")"
STUB_MODE=oversized_fail sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1
t T20_oversized_failure_preserved 7 $?

# T21: current official headless docs use this unauthenticated error.
STUB_MODE=auth_required sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1
t T21_current_auth_required_classified 4 $?

# T22-T27b: --model pass-through. The stub records one argv entry per line.
ARGS="$TMP/agy_args.txt"
export STUB_ARGS="$ARGS"
# model_after_flag: print the argv entry right after --model (empty if none).
model_after_flag() { awk 'prev == "--model" { print; exit } { prev = $0 }' "$ARGS"; }
# T22 --model forwarded verbatim as `--model <id>` -> 0
rm -f "$ARGS"; STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --model gemini-3.8-flash-low >/dev/null 2>&1
t T22_model_forwarded 0 $?
[ "$(model_after_flag)" = "gemini-3.8-flash-low" ]; t T22b_model_value_verbatim 0 $?
# T23 no --model -> agy gets no --model, so its own default applies
rm -f "$ARGS"; STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1
t T23_no_model_runs 0 $?
grep -qx -- '--model' "$ARGS"; t T23b_no_model_flag_passed 1 $?
# T24 --model with no value -> 2, agy never runs
rm -f "$ARGS"; STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --model >/dev/null 2>&1
t T24_model_missing_value 2 $?
[ ! -e "$ARGS" ]; t T24b_agy_not_run 0 $?
# T25 flag-shaped value is refused, not swallowed -> 2. It is the LAST
# argument, so without the guard agy would run with model "--verify-sentinel".
rm -f "$ARGS"; STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --model --verify-sentinel >/dev/null 2>&1
t T25_model_flag_shaped_value 2 $?
[ ! -e "$ARGS" ]; t T25b_agy_not_run 0 $?
# T26 --model mixed with verify flags, no timeout positional -> 0, still forwarded
rm -f "$OUT" "$ARGS"; STUB_MODE=record_write sh "$WRAPPER" "$BRIEF" "$WS" --verify-file "$OUT" --model claude-sonnet-5-5-low --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1
t T26_model_with_verify_flags 0 $?
[ "$(model_after_flag)" = "claude-sonnet-5-5-low" ]; t T26b_model_forwarded_with_verify 0 $?
# T27 auth/quota failure with --model -> 4, plus the retry-without-model hint
STUB_MODE=auth_fail sh "$WRAPPER" "$BRIEF" "$WS" 60 --model some-id >/dev/null 2>"$TMP/err.txt"
t T27_auth_with_model 4 $?
grep -q 'retry without --model' "$TMP/err.txt"; t T27b_model_retry_hint 0 $?

# Effort feature-positive cases fail before --effort exists. Bad-argument and
# absent-flag cases also preserve fail-closed/default behavior; those are
# preservation checks rather than claims that every new case failed pre-fix.
effort_after_flag() { if [ -f "$ARGS" ]; then awk 'prev == "--effort" { print; exit } { prev = $0 }' "$ARGS"; fi; }
flag_count() { if [ -f "$ARGS" ]; then grep -cx -- "$1" "$ARGS"; else printf '0\n'; fi; }
rm -f "$ARGS"
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --effort medium >"$TMP/effort-status.txt" 2>&1
t T28_effort_alone 0 $?
[ "$(effort_after_flag)" = medium ]; t T28b_effort_value 0 $?
t T28c_effort_does_not_add_model 0 "$(flag_count --model)"
grep -q 'effort=medium' "$TMP/effort-status.txt"; t T28d_requested_effort_label 0 $?

rm -f "$ARGS"
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1
t T29_default_run 0 $?
t T29b_no_effort_override 0 "$(flag_count --effort)"

rm -f "$OUT" "$ARGS"
STUB_MODE=record_write sh "$WRAPPER" "$BRIEF" "$WS" --verify-file "$OUT" --model gemini-4-argon-high --effort high --verify-sentinel SENTINEL-OK >/dev/null 2>&1
t T30_argon_and_effort_with_verification 0 $?
[ -f "$ARGS" ] && [ "$(model_after_flag)" = gemini-4-argon-high ]; t T30b_argon_model_verbatim 0 $?
[ "$(effort_after_flag)" = high ]; t T30c_effort_with_model 0 $?
t T30d_one_model_pair 1 "$(flag_count --model)"
t T30e_one_effort_pair 1 "$(flag_count --effort)"

rm -f "$ARGS"
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --effort >/dev/null 2>&1
t T31_effort_missing_value 2 $?
[ ! -e "$ARGS" ]; t T31b_missing_effort_never_runs 0 $?
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --effort --model gemini-4-argon-high >/dev/null 2>&1
t T32_effort_flag_shaped_value 2 $?
[ ! -e "$ARGS" ]; t T32b_flag_shaped_effort_never_runs 0 $?
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --effort '' >/dev/null 2>&1
t T33_empty_effort_value 2 $?
[ ! -e "$ARGS" ]; t T33b_empty_effort_never_runs 0 $?

rm -f "$ARGS"
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --effort low --model gemini-4-argon-low >/dev/null 2>&1
t T34_effort_before_model 0 $?
[ -f "$ARGS" ] && [ "$(model_after_flag)" = gemini-4-argon-low ]; t T34b_reverse_argon_model 0 $?
[ "$(effort_after_flag)" = low ]; t T34c_reverse_effort 0 $?
rm -f "$ARGS"
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --effort low --effort high >/dev/null 2>&1
t T35_repeated_effort_runs 0 $?
[ "$(effort_after_flag)" = high ]; t T35b_last_effort_wins 0 $?
t T35c_no_duplicate_effort_pairs 1 "$(flag_count --effort)"

rm -f "$ARGS"
STUB_MODE=effort_fail sh "$WRAPPER" "$BRIEF" "$WS" 60 --model gemini-4-argon-high --effort max >/dev/null 2>&1
t T36_native_effort_error_preserved 7 $?
[ "$(effort_after_flag)" = max ]; t T36b_native_validates_model_support 0 $?
STUB_MODE=auth_fail sh "$WRAPPER" "$BRIEF" "$WS" 60 --model gemini-4-argon-high --effort high >/dev/null 2>"$TMP/effort-auth.txt"
t T37_auth_classification_unchanged 4 $?
grep -q 'effort=high' "$TMP/effort-auth.txt"; t T37b_auth_effort_label 0 $?

rm -f "$ARGS"
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --effort 'high; literal value' >/dev/null 2>&1
t T38_effort_argument_is_data 0 $?
[ "$(effort_after_flag)" = 'high; literal value' ]; t T38b_effort_single_argv_entry 0 $?

# T39: duplicate --verify-sentinel rejected with exit 2 before agy runs
rm -f "$ARGS"
STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-sentinel "A" --verify-sentinel "B" >/dev/null 2>&1
t T39_duplicate_verify_sentinel 2 $?
[ ! -e "$ARGS" ]; t T39b_duplicate_sentinel_agy_not_run 0 $?

# T40: relative --verify-file resolved against $WS from a different cwd
OTHERCWD="$TMP/othercwd"; mkdir -p "$OTHERCWD"
printf 'decoy SENTINEL-OK\n' > "$OTHERCWD/rel_only_in_cwd.md"
rm -f "$WS/rel_in_ws.md"
( cd "$OTHERCWD" && STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "rel_only_in_cwd.md" --verify-sentinel "SENTINEL-OK" ) >/dev/null 2>&1
t T40_relative_verify_ignores_cwd_decoy 3 $?
STUB_OUT="$WS/rel_in_ws.md"
( cd "$OTHERCWD" && STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "rel_in_ws.md" --verify-sentinel "SENTINEL-OK" ) >/dev/null 2>&1
t T40b_relative_verify_resolves_to_ws 0 $?
STUB_OUT="$OUT"

# T41: child stdin is closed (</dev/null) even when caller pipes stdin
STDIN_CAPTURED="$TMP/stdin_captured.txt"
export STUB_STDIN="$STDIN_CAPTURED"
rm -f "$STDIN_CAPTURED"
printf 'SHOULD_NOT_REACH_AGY\n' | STUB_MODE=capture_stdin sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1
t T41_closed_stdin_exits_0 0 $?
[ -f "$STDIN_CAPTURED" ] && [ ! -s "$STDIN_CAPTURED" ]; t T41b_stdin_was_empty 0 $?

# T42-T45: opt-in --scope-check
RH_STUB="$TMP/rh_stub"
cat > "$RH_STUB" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" >> "$RH_ARGS"
case "$*" in
  *--write-snapshot*)
    prev=""
    snap=""
    for a in "$@"; do
      if [ "$prev" = "--write-snapshot" ]; then snap="$a"; break; fi
      prev="$a"
    done
    [ -n "$snap" ] && printf '{"files":0}\n' > "$snap"
    exit 0
    ;;
  *)
    exit "${RH_CHECK_EXIT:-0}"
    ;;
esac
EOF
chmod +x "$RH_STUB"
export RH_ARGS="$TMP/rh_args.txt"

rm -f "$ARGS"
RESEARCH_HUB_BIN="$RH_STUB" STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --scope-check >/dev/null 2>&1
t T42_scope_check_missing_allowed 2 $?
[ ! -e "$ARGS" ]; t T42b_scope_missing_allowed_no_agy 0 $?

rm -f "$ARGS"
RESEARCH_HUB_BIN="$TMP/definitely-no-research-hub" STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 --scope-check --allowed "a.md" >/dev/null 2>&1
t T43_scope_check_missing_bin 2 $?
[ ! -e "$ARGS" ]; t T43b_scope_missing_bin_no_agy 0 $?

GITWS="$TMP/gitws"; mkdir -p "$GITWS"
git -C "$GITWS" init >/dev/null 2>&1
git -C "$GITWS" config user.email "test@example.com"
git -C "$GITWS" config user.name "Test"
printf 'init\n' > "$GITWS/a.md"
git -C "$GITWS" add a.md
git -C "$GITWS" commit -m "init" >/dev/null 2>&1
HEAD_SHA="$(git -C "$GITWS" rev-parse --verify HEAD)"

rm -f "$RH_ARGS"
RESEARCH_HUB_BIN="$RH_STUB" RH_CHECK_EXIT=0 STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$GITWS" 60 --scope-check --allowed "a.md" --allowed "b.md" --expected "out.md" >/dev/null 2>&1
t T44_scope_check_pass 0 $?
grep -qx -- "--baseline-commit" "$RH_ARGS" && grep -qx -- "$HEAD_SHA" "$RH_ARGS"; t T44b_baseline_commit_passed 0 $?
grep -qx -- "--allowed" "$RH_ARGS" && grep -qx -- "a.md" "$RH_ARGS" && grep -qx -- "b.md" "$RH_ARGS"; t T44c_allowed_paths_passed 0 $?
grep -qx -- "--expected" "$RH_ARGS" && grep -qx -- "out.md" "$RH_ARGS" && grep -qx -- "--no-compile" "$RH_ARGS"; t T44d_expected_and_nocompile_passed 0 $?
SNAP_ARG="$(awk 'prev == "--write-snapshot" { print; exit } { prev = $0 }' "$RH_ARGS")"
case "$SNAP_ARG" in
  "$GITWS"/*|*"/gitws/"*) echo "FAIL T44e_snapshot_outside_ws (inside ws: $SNAP_ARG)"; FAILS=$((FAILS+1)) ;;
  *) [ -n "$SNAP_ARG" ] && echo "PASS T44e_snapshot_outside_ws (exit 0)" || { echo "FAIL T44e_snapshot_outside_ws (empty)"; FAILS=$((FAILS+1)); } ;;
esac

rm -f "$RH_ARGS"
RESEARCH_HUB_BIN="$RH_STUB" RH_CHECK_EXIT=1 STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$GITWS" 60 --scope-check --allowed "a.md" >/dev/null 2>"$TMP/scope_err.txt"
t T45_scope_check_fail 3 $?
grep -q 'run_agy: SCOPE CHECK FAILED (exit 3)' "$TMP/scope_err.txt"; t T45b_scope_fail_stderr 0 $?

# T46: MSYS2 /c/... path normalization on Windows Git Bash
case "$(uname -s 2>/dev/null || true)" in
  MINGW*|MSYS*|CYGWIN*)
    if command -v cygpath >/dev/null 2>&1; then
      rm -f "$ARGS"
      STUB_MODE=record_args sh "$WRAPPER" "$BRIEF" "$WS" 60 >/dev/null 2>&1
      t T46_msys_runs 0 $?
      ADD_DIR_ARG="$(awk 'prev == "--add-dir" { print; exit } { prev = $0 }' "$ARGS")"
      case "$ADD_DIR_ARG" in
        [A-Za-z]:/*) echo "PASS T46b_add_dir_normalized_mixed (exit 0)" ;;
        *) echo "FAIL T46b_add_dir_normalized_mixed — got '$ADD_DIR_ARG'"; FAILS=$((FAILS+1)) ;;
      esac
      PROMPT_ARG="$(awk 'prev == "--print" { print; exit } { prev = $0 }' "$ARGS")"
      case "$PROMPT_ARG" in
        "Read "[A-Za-z]:/*) echo "PASS T46c_brief_normalized_mixed (exit 0)" ;;
        *) echo "FAIL T46c_brief_normalized_mixed — got '$PROMPT_ARG'"; FAILS=$((FAILS+1)) ;;
      esac
    fi
    ;;
esac

# T47: Python timeout fallback kills process group & orphan descendant holding stdout
PY_CHECK=""
if command -v python3 >/dev/null 2>&1; then PY_CHECK="python3"
elif command -v python >/dev/null 2>&1; then PY_CHECK="python"; fi
if [ -n "$PY_CHECK" ] && "$PY_CHECK" -c "import os, sys; sys.exit(0 if os.name == 'posix' else 1)" 2>/dev/null; then
  NO_TIMEOUT_BIN="$TMP/no_timeout_bin"
  mkdir -p "$NO_TIMEOUT_BIN"
  for _c in sh cat head tail grep rm mkdir mktemp uname awk wc dd chmod printf cygpath git python3 python kill sleep; do
    _src="$(command -v "$_c" 2>/dev/null || true)"
    if [ -n "$_src" ]; then
      printf '#!/bin/sh\nexec "%s" "$@"\n' "$_src" > "$NO_TIMEOUT_BIN/$_c"
      chmod +x "$NO_TIMEOUT_BIN/$_c"
    fi
  done
  ORPHAN_PID_FILE="$TMP/orphan_sleep.pid"
  export STUB_ORPHAN_PID="$ORPHAN_PID_FILE"
  rm -f "$ORPHAN_PID_FILE"
  PATH="$NO_TIMEOUT_BIN" STUB_MODE=spawn_orphan_sleep sh "$WRAPPER" "$BRIEF" "$WS" 31 >/dev/null 2>&1
  t T47_python_fallback_orphan_timeout 124 $?
  ORPHAN_PID="$(cat "$ORPHAN_PID_FILE" 2>/dev/null || true)"
  _waited=0
  while [ -n "$ORPHAN_PID" ] && kill -0 "$ORPHAN_PID" 2>/dev/null && [ "$_waited" -lt 10 ]; do
    sleep 0.2
    _waited=$((_waited + 1))
  done
  if [ -n "$ORPHAN_PID" ] && ! kill -0 "$ORPHAN_PID" 2>/dev/null; then
    echo "PASS T47b_orphan_descendant_killed (exit 0)"
  else
    echo "FAIL T47b_orphan_descendant_killed — pid '$ORPHAN_PID' still alive"
    [ -n "$ORPHAN_PID" ] && kill -9 "$ORPHAN_PID" 2>/dev/null || true
    FAILS=$((FAILS+1))
  fi

  # T48: External SIGTERM to Python timeout supervisor kills child process group (no orphan)
  T48_BIN="$TMP/t48_bin"
  cp -R "$NO_TIMEOUT_BIN" "$T48_BIN"
  for _py in python3 python; do
    _src="$(command -v "$_py" 2>/dev/null || true)"
    if [ -n "$_src" ]; then
      printf '#!/bin/sh\n[ -n "${T48_PY_PID_FILE:-}" ] && printf "%%s\\n" "$$" > "$T48_PY_PID_FILE"\nexec "%s" "$@"\n' "$_src" > "$T48_BIN/$_py"
      chmod +x "$T48_BIN/$_py"
    fi
  done
  PY_PID_FILE="$TMP/t48_py.pid"
  T48_ORPHAN_PID="$TMP/t48_orphan.pid"
  rm -f "$PY_PID_FILE" "$T48_ORPHAN_PID"
  PATH="$T48_BIN" T48_PY_PID_FILE="$PY_PID_FILE" STUB_ORPHAN_PID="$T48_ORPHAN_PID" STUB_MODE=spawn_child_wait sh "$WRAPPER" "$BRIEF" "$WS" 31 >/dev/null 2>&1 &
  WRAPPER_PID=$!
  _waited=0
  while { [ ! -s "$PY_PID_FILE" ] || [ ! -s "$T48_ORPHAN_PID" ]; } && [ "$_waited" -lt 50 ]; do
    sleep 0.1
    _waited=$((_waited + 1))
  done
  sleep 0.2
  PY_PID="$(cat "$PY_PID_FILE" 2>/dev/null || true)"
  T48_CHILD_PID="$(cat "$T48_ORPHAN_PID" 2>/dev/null || true)"
  if [ -n "$PY_PID" ]; then
    kill -TERM "$PY_PID" 2>/dev/null || true
  fi
  wait "$WRAPPER_PID"
  t T48_python_sigterm_exit 143 $?
  _waited=0
  while [ -n "$T48_CHILD_PID" ] && kill -0 "$T48_CHILD_PID" 2>/dev/null && [ "$_waited" -lt 20 ]; do
    sleep 0.1
    _waited=$((_waited + 1))
  done
  if [ -n "$T48_CHILD_PID" ] && ! kill -0 "$T48_CHILD_PID" 2>/dev/null; then
    echo "PASS T48b_sigterm_grandchild_killed (exit 0)"
  else
    echo "FAIL T48b_sigterm_grandchild_killed — pid '$T48_CHILD_PID' still alive"
    [ -n "$T48_CHILD_PID" ] && kill -9 "$T48_CHILD_PID" 2>/dev/null || true
    [ -n "$PY_PID" ] && kill -9 "$PY_PID" 2>/dev/null || true
    FAILS=$((FAILS+1))
  fi
fi

# T49-T50: Defect 1.7 --verify-file freshness check against pre-existing stale outputs
printf 'result body SENTINEL-OK\n' > "$OUT"
STUB_MODE=ok sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-sentinel "SENTINEL-OK" >/dev/null 2>"$TMP/stale_err.txt"
t T49_verify_stale_preexisting_fails 3 $?
grep -q 'stale pre-existing file' "$TMP/stale_err.txt"; t T49b_verify_stale_stderr 0 $?

printf 'prior run SENTINEL-OK\n' > "$OUT"
STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1
t T50_verify_preexisting_rewritten_passes 0 $?

printf 'result body SENTINEL-OK\n' > "$OUT"
STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-sentinel "SENTINEL-OK" >/dev/null 2>&1
t T50b_verify_preexisting_same_bytes_rewritten_passes 0 $?

SECOND_STALE="$TMP/second_stale.md"
rm -f "$OUT"
printf 'result body SENTINEL-OK\n' > "$SECOND_STALE"
STUB_MODE=ok_write sh "$WRAPPER" "$BRIEF" "$WS" 60 --verify-file "$OUT" --verify-file "$SECOND_STALE" --verify-sentinel "SENTINEL-OK" >/dev/null 2>"$TMP/multi_stale_err.txt"
t T51_multi_verify_second_stale_fails 3 $?
grep -q 'stale pre-existing file' "$TMP/multi_stale_err.txt"; t T51b_multi_verify_stale_stderr 0 $?

echo "failures: $FAILS"
exit "$FAILS"
