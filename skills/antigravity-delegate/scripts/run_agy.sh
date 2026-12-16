#!/bin/sh
# run_agy.sh — wrapper for the antigravity-delegate lane.
# Ports run_codex.sh's discipline to agy: brief-on-disk, absolute
# workspace grant, accept-edits + skip-permissions (print mode is
# plan-only+silent without accept-edits, and the default request-review
# tool permission cannot be answered non-interactively — mc11), capped
# log, bounded timeout, TRUE exit-code propagation, verify-file guard,
# auth/quota failure classification, and opt-in scope verification.
#
# Usage: run_agy.sh <absolute-brief-path> <absolute-workspace-dir> [timeout-sec>30]
#                   [--verify-file <path>]... [--verify-sentinel <string>]
#                   [--model <id>] [--effort <level>]
#                   [--scope-check] [--allowed <path>]... [--expected <path>]...
# --model passes `agy --model <id>` (ids: `agy models`); without it agy's
# own default model applies. The wrapper never picks a model itself.
# --effort is an independent per-call override; agy validates model support.
# Exit: agy's (or timeout's, e.g. 124) exit code;
#       2 usage/environment error (bad args, missing brief/workspace/agy,
#         duplicate --verify-sentinel, invalid --scope-check setup);
#       3 verify/scope failed — agy exited 0 but a --verify-file output is
#         missing/empty, stale (unchanged from pre-run), lacks --verify-sentinel
#         (F13 "liar mode"), or opt-in --scope-check detected out-of-scope edits
#         / missing expected files;
#       4 auth/quota failure — agy exited NONZERO and the log matches
#         known credential/rate-limit signatures (re-auth: run `agy`
#         interactively once; storage depends on installed agy version).
#         Fail-safe direction by design: classification only ever
#         REFINES an already-failed run — an RC=0 run is never
#         reclassified (briefs/task text can legitimately contain words
#         like "quota" or "unauthorized"); the hint is heuristic and can
#         misfire on unrelated failures whose logs mention these words.
# Collision caveat: agy itself may natively exit 2/3/4; the wrapper
# injects 3 only when RC=0 (verify/scope guard) and 4 only on RC!=0 + log
# match — a native agy 3/4 passes through unchanged, so disambiguate by
# the stderr line ('VERIFY FAILED' / 'SCOPE CHECK FAILED' / 'reclassified
# as AUTH/QUOTA' vs the generic passthrough message), not by the number alone.
set -u

norm_path() {
  case "$(uname -s 2>/dev/null || true)" in
    MINGW*|MSYS*|CYGWIN*)
      if command -v cygpath >/dev/null 2>&1; then
        cygpath -m -- "$1" 2>/dev/null || printf '%s\n' "$1"
        return
      fi
      ;;
  esac
  printf '%s\n' "$1"
}

BRIEF="${1:-}"; WS="${2:-}"
if [ -z "$BRIEF" ] || [ -z "$WS" ]; then
  echo "usage: run_agy.sh <absolute-brief-path> <absolute-workspace-dir> [timeout-sec>30] [--verify-file <path>]... [--verify-sentinel <string>] [--model <id>] [--effort <level>] [--scope-check] [--allowed <path>]... [--expected <path>]..." >&2
  exit 2
fi
shift 2

# Optional third positional (timeout) — only if it is not a flag.
SECS=300
if [ $# -gt 0 ]; then
  case "$1" in
    --*) : ;;
    *) SECS="$1"; shift ;;
  esac
fi

# Optional flags. POSIX sh has no arrays: newline-join repeatable path lists
# (paths with embedded newlines are not supported — acceptable for .ai/
# result files and scope paths, which these guards exist to check).
VERIFY_FILES=""
VERIFY_SENTINEL=""
HAS_VERIFY_SENTINEL=0
AGY_MODEL=""
AGY_EFFORT=""
SCOPE_CHECK=0
ALLOWED_PATHS=""
EXPECTED_PATHS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --verify-file)
      [ -n "${2:-}" ] || { echo "--verify-file needs a path" >&2; exit 2; }
      VERIFY_FILES="${VERIFY_FILES}${2}
"
      shift 2 ;;
    --verify-sentinel)
      [ -n "${2:-}" ] || { echo "--verify-sentinel needs a string" >&2; exit 2; }
      if [ "$HAS_VERIFY_SENTINEL" -eq 1 ]; then
        echo "run_agy: duplicate --verify-sentinel is not allowed" >&2
        exit 2
      fi
      VERIFY_SENTINEL="$2"
      HAS_VERIFY_SENTINEL=1
      shift 2 ;;
    --model)
      # Refuse a flag-shaped value: `--model --verify-file x` would
      # otherwise swallow the next flag and run with a bogus model id.
      case "${2:-}" in
        ""|-*) echo "--model needs a model id (see 'agy models')" >&2; exit 2 ;;
      esac
      AGY_MODEL="$2"
      shift 2 ;;
    --effort)
      case "${2:-}" in
        ""|-*) echo "--effort needs a level (see 'agy --help')" >&2; exit 2 ;;
      esac
      AGY_EFFORT="$2"
      shift 2 ;;
    --scope-check)
      SCOPE_CHECK=1
      shift ;;
    --allowed)
      case "${2:-}" in
        ""|-*) echo "--allowed needs a path" >&2; exit 2 ;;
      esac
      ALLOWED_PATHS="${ALLOWED_PATHS}${2}
"
      shift 2 ;;
    --expected)
      case "${2:-}" in
        ""|-*) echo "--expected needs a path" >&2; exit 2 ;;
      esac
      EXPECTED_PATHS="${EXPECTED_PATHS}${2}
"
      shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

case "$BRIEF" in
  /*|[A-Za-z]:*) : ;;
  *) echo "brief must be an ABSOLUTE path (agy only sees the granted workspace, not this shell's cwd)" >&2; exit 2 ;;
esac
case "$WS" in
  /*|[A-Za-z]:*) : ;;
  *) echo "workspace must be an ABSOLUTE path (agy --add-dir requirement)" >&2; exit 2 ;;
esac
if [ ! -f "$BRIEF" ]; then echo "brief not found: $BRIEF" >&2; exit 2; fi
if [ ! -d "$WS" ]; then echo "workspace not found: $WS" >&2; exit 2; fi
if ! [ "$SECS" -gt 30 ] 2>/dev/null; then
  echo "timeout-sec must be an integer > 30 (margin needed for --print-timeout)" >&2
  exit 2
fi

BRIEF=$(norm_path "$BRIEF")
WS=$(norm_path "$WS")

# AGY_BIN override exists for the test suite (a stub binary); production
# callers omit it and get the real `agy` from PATH. Test-only escape
# hatch — not meant for environments that accept untrusted env input
# (an attacker controlling env already controls PATH anyway).
AGY_BIN="${AGY_BIN:-agy}"
if ! command -v "$AGY_BIN" >/dev/null 2>&1; then
  echo "run_agy: '$AGY_BIN' not found on PATH — install Antigravity CLI:" >&2
  echo "  curl -fsSL https://antigravity.google/cli/install.sh | bash   (or winget: Google.AntigravityCLI)" >&2
  exit 2
fi

RESEARCH_HUB_BIN="${RESEARCH_HUB_BIN:-research-hub}"
if [ "$SCOPE_CHECK" -eq 1 ]; then
  if [ -z "$ALLOWED_PATHS" ]; then
    echo "run_agy: --scope-check requires at least one --allowed <path>" >&2
    exit 2
  fi
  if ! command -v "$RESEARCH_HUB_BIN" >/dev/null 2>&1; then
    echo "run_agy: '$RESEARCH_HUB_BIN' not found on PATH (--scope-check requires research-hub)" >&2
    exit 2
  fi
fi

TIMEOUT_BIN=""
PYTHON_BIN=""
if command -v timeout >/dev/null 2>&1; then
  TIMEOUT_BIN="timeout"
elif command -v gtimeout >/dev/null 2>&1; then
  TIMEOUT_BIN="gtimeout"
elif command -v python3 >/dev/null 2>&1; then
  PYTHON_BIN="python3"
elif command -v python >/dev/null 2>&1; then
  PYTHON_BIN="python"
else
  echo "run_agy: no timeout utility found (tried timeout, gtimeout, python3, python)" >&2
  exit 2
fi

run_with_timeout() {
  _secs="$1"
  shift
  if [ -n "$TIMEOUT_BIN" ]; then
    "$TIMEOUT_BIN" "$_secs" "$@" </dev/null
  else
    "$PYTHON_BIN" -c '
import os, signal, subprocess, sys, threading, time

secs = int(sys.argv[1])
cmd = sys.argv[2:]
deadline = time.monotonic() + secs

kwargs = {
    "stdin": subprocess.DEVNULL,
    "stdout": subprocess.PIPE,
    "stderr": subprocess.STDOUT,
    "bufsize": 0,
}
if os.name == "posix":
    kwargs["start_new_session"] = True
elif os.name == "nt":
    kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP

p = subprocess.Popen(cmd, **kwargs)

def kill_tree():
    if os.name == "posix":
        try:
            os.killpg(p.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            p.wait(timeout=0.5)
        except subprocess.TimeoutExpired:
            pass
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    elif os.name == "nt":
        try:
            subprocess.run(
                ["taskkill.exe", "/T", "/F", "/PID", str(p.pid)],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5,
            )
        except Exception:
            pass
        try:
            p.kill()
        except Exception:
            pass
    else:
        try:
            p.kill()
        except Exception:
            pass

t = None
_terminating = False

def terminate_and_exit(code):
    global _terminating
    if _terminating:
        return
    _terminating = True
    for _s in (getattr(signal, "SIGTERM", None), getattr(signal, "SIGINT", None)):
        if _s is not None:
            try:
                signal.signal(_s, signal.SIG_IGN)
            except (OSError, ValueError):
                pass
    kill_tree()
    try:
        p.stdout.close()
    except Exception:
        pass
    if t is not None and t.is_alive():
        try:
            t.join(timeout=1.0)
        except RuntimeError:
            pass
    try:
        p.wait(timeout=1.0)
    except Exception:
        pass
    sys.exit(code)

def handle_signal(signum, _frame):
    terminate_and_exit(128 + signum)

for _sig in (getattr(signal, "SIGTERM", None), getattr(signal, "SIGINT", None)):
    if _sig is not None:
        try:
            signal.signal(_sig, handle_signal)
        except (OSError, ValueError):
            pass

def pump():
    out = sys.stdout.buffer
    try:
        while True:
            chunk = p.stdout.read(8192)
            if not chunk:
                break
            out.write(chunk)
            out.flush()
    except Exception:
        pass

t = threading.Thread(target=pump, daemon=True)
t.start()

rem = max(0.0, deadline - time.monotonic())
try:
    rc = p.wait(timeout=rem)
except subprocess.TimeoutExpired:
    terminate_and_exit(124)

rem = max(0.0, deadline - time.monotonic())
t.join(timeout=rem)
if t.is_alive():
    terminate_and_exit(124)

sys.exit(128 - rc if rc < 0 else rc)
' "$_secs" "$@" </dev/null
  fi
}

LOG="${BRIEF%.md}_log.txt"
PRINT_TIMEOUT="$((SECS - 30))s"

# POSIX-safe true-exit-code capture: $? after a pipeline is the LAST
# command's (head's, ~always 0) — route agy's real status through a
# temp file instead (the run_codex.sh port initially regressed this).
STATUS_FILE="${LOG}.status.$$"
VERIFY_TMPDIR=""
SCOPE_TMPDIR=""
cleanup() {
  [ -n "${STATUS_FILE:-}" ] && rm -f "$STATUS_FILE"
  [ -n "${VERIFY_TMPDIR:-}" ] && rm -rf "$VERIFY_TMPDIR"
  [ -n "${SCOPE_TMPDIR:-}" ] && rm -rf "$SCOPE_TMPDIR"
}
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

FP_PYTHON=""
FP_PYTHON_CHECKED=0
FP_PY_CODE='
import hashlib, os, sys
p = sys.argv[1]
st = os.stat(p)
sec, nsec = divmod(st.st_mtime_ns, 1000000000)
h = hashlib.sha256()
with open(p, "rb") as f:
    while True:
        b = f.read(65536)
        if not b:
            break
        h.update(b)
sys.stdout.buffer.write((h.hexdigest() + " " + str(sec) + " " + str(nsec) + "\n").encode("ascii"))
'

fingerprint_file() {
  _fp_target="$1"
  [ -r "$_fp_target" ] || return 1
  if [ "$FP_PYTHON_CHECKED" -eq 0 ]; then
    FP_PYTHON_CHECKED=1
    if [ -n "${PYTHON_BIN:-}" ]; then
      FP_PYTHON="$PYTHON_BIN"
    else
      for _cand in python3 python; do
        if command -v "$_cand" >/dev/null 2>&1; then
          FP_PYTHON="$_cand"
          break
        fi
      done
    fi
  fi
  if [ -n "$FP_PYTHON" ]; then
    _fp_norm=$(norm_path "$_fp_target")
    _fp_out=$("$FP_PYTHON" -c "$FP_PY_CODE" "$_fp_norm" 2>/dev/null) || _fp_out=""
    case "$_fp_out" in
      [0-9a-f]*\ -*[0-9]*\ [0-9]*|[0-9a-f]*\ [0-9]*\ [0-9]*)
        printf '%s\n' "$_fp_out"
        return 0
        ;;
    esac
    if [ "$FP_PYTHON" = "python3" ] && command -v python >/dev/null 2>&1; then
      FP_PYTHON="python"
      _fp_out=$("$FP_PYTHON" -c "$FP_PY_CODE" "$_fp_norm" 2>/dev/null) || _fp_out=""
      case "$_fp_out" in
        [0-9a-f]*\ -*[0-9]*\ [0-9]*|[0-9a-f]*\ [0-9]*\ [0-9]*)
          printf '%s\n' "$_fp_out"
          return 0
          ;;
      esac
    fi
    FP_PYTHON=""
  fi

  _fp_sha=""
  if command -v sha256sum >/dev/null 2>&1; then
    _fp_sha=$(sha256sum < "$_fp_target" 2>/dev/null | awk '{print $1}')
  elif command -v shasum >/dev/null 2>&1; then
    _fp_sha=$(shasum -a 256 < "$_fp_target" 2>/dev/null | awk '{print $1}')
  elif command -v openssl >/dev/null 2>&1; then
    _fp_sha=$(openssl dgst -sha256 < "$_fp_target" 2>/dev/null | awk '{print $NF}')
  fi
  [ -n "$_fp_sha" ] || return 1

  _fp_raw_mtime=""
  if command -v stat >/dev/null 2>&1; then
    _fp_raw_mtime=$(stat -L --format='%.9Y' -- "$_fp_target" 2>/dev/null) || _fp_raw_mtime=""
    case "$_fp_raw_mtime" in
      -*[0-9]*|[0-9]*) : ;;
      *) _fp_raw_mtime="" ;;
    esac
    if [ -z "$_fp_raw_mtime" ]; then
      _fp_raw_mtime=$(stat -L -f '%Fm' -- "$_fp_target" 2>/dev/null) || _fp_raw_mtime=""
      case "$_fp_raw_mtime" in
        -*[0-9]*|[0-9]*) : ;;
        *) _fp_raw_mtime="" ;;
      esac
    fi
    if [ -z "$_fp_raw_mtime" ]; then
      _fp_raw_mtime=$(stat -L -c '%Y' -- "$_fp_target" 2>/dev/null) || _fp_raw_mtime=""
      case "$_fp_raw_mtime" in
        -*[0-9]*|[0-9]*) : ;;
        *) _fp_raw_mtime="" ;;
      esac
    fi
    if [ -z "$_fp_raw_mtime" ]; then
      _fp_raw_mtime=$(stat -L -f '%m' -- "$_fp_target" 2>/dev/null) || _fp_raw_mtime=""
      case "$_fp_raw_mtime" in
        -*[0-9]*|[0-9]*) : ;;
        *) _fp_raw_mtime="" ;;
      esac
    fi
  fi
  [ -n "$_fp_raw_mtime" ] || return 1

  _fp_sec_nsec=$(printf '%s\n' "$_fp_raw_mtime" | awk -F. '{
    s = $1; f = (NF > 1 ? $2 : "");
    gsub(/[^0-9-]/, "", s);
    gsub(/[^0-9]/, "", f);
    while (length(f) < 9) f = f "0";
    f = substr(f, 1, 9);
    sub(/^0+/, "", f);
    if (f == "") f = "0";
    printf "%s %s\n", s, f
  }')
  [ -n "$_fp_sec_nsec" ] || return 1
  printf '%s %s\n' "$_fp_sha" "$_fp_sec_nsec"
}

BEFORE_SNAP=""
BASELINE_COMMIT=""
if [ "$SCOPE_CHECK" -eq 1 ]; then
  SCOPE_TMPDIR="$(mktemp -d 2>/dev/null || true)"
  if [ -z "$SCOPE_TMPDIR" ] || [ ! -d "$SCOPE_TMPDIR" ]; then
    echo "run_agy: failed to create temporary directory for --scope-check" >&2
    exit 2
  fi
  BEFORE_SNAP="$(norm_path "$SCOPE_TMPDIR/before_snapshot.json")"
  if ! "$RESEARCH_HUB_BIN" context check-scope --vault "$WS" --write-snapshot "$BEFORE_SNAP" >/dev/null; then
    echo "run_agy: failed to write pre-run scope snapshot" >&2
    exit 2
  fi
  if command -v git >/dev/null 2>&1; then
    BASELINE_COMMIT="$(git -C "$WS" rev-parse --verify HEAD 2>/dev/null || true)"
  fi
fi

if [ -n "$VERIFY_FILES" ]; then
  VERIFY_TMPDIR="$(mktemp -d 2>/dev/null || true)"
  if [ -z "$VERIFY_TMPDIR" ] || [ ! -d "$VERIFY_TMPDIR" ]; then
    echo "run_agy: failed to create temporary directory for --verify-file" >&2
    exit 2
  fi
  VF_IDX=0
  OLDIFS=$IFS
  IFS='
'
  set -f
  for VF in $VERIFY_FILES; do
    IFS=$OLDIFS
    VF_IDX=$((VF_IDX + 1))
    case "$VF" in
      /*|[A-Za-z]:*) VF_PATH="$VF" ;;
      *) VF_PATH="${WS%/}/$VF" ;;
    esac
    if [ -f "$VF_PATH" ]; then
      if ! fingerprint_file "$VF_PATH" > "$VERIFY_TMPDIR/$VF_IDX.pre"; then
        echo "run_agy: failed to fingerprint pre-existing --verify-file: $VF_PATH" >&2
        exit 2
      fi
    fi
    IFS='
'
  done
  set +f
  IFS=$OLDIFS
fi

# Flags are fully parsed, so the positional list is free to carry the
# independent override pairs (POSIX sh has no arrays).
set --
[ -n "$AGY_MODEL" ] && set -- "$@" --model "$AGY_MODEL"
[ -n "$AGY_EFFORT" ] && set -- "$@" --effort "$AGY_EFFORT"
# Labels describe requested overrides, not the effective native configuration.
MODEL_LABEL="${AGY_MODEL:-default}"
EFFORT_LABEL="${AGY_EFFORT:-default}"
{
  run_with_timeout "$SECS" "$AGY_BIN" --print \
    "Read $BRIEF in this workspace and execute it verbatim. Follow its scope
confirmation, acceptance checks, and result-file instructions exactly.
Do not run any git commands. Reply with the one-line status the brief
requests." \
    --add-dir "$WS" \
    --mode accept-edits \
    --dangerously-skip-permissions \
    --print-timeout "$PRINT_TIMEOUT" \
    ${1+"$@"}
  echo $? > "$STATUS_FILE"
} </dev/null 2>&1 | {
  # Keep the pipe open after the 10 MiB cap. Closing it with head alone
  # sends SIGPIPE to a verbose delegate before it writes its result or
  # records its real status. Drain excess bytes without growing the log.
  head -c 10485760
  cat >/dev/null
} > "$LOG"
RC=$(cat "$STATUS_FILE" 2>/dev/null || echo 1)
rm -f "$STATUS_FILE"
tail -3 "$LOG"

if [ "$RC" -ne 0 ]; then
  # Classify the failure (advisory refinement of an already-nonzero RC).
  # Misclassification direction annotated: a missed match falls through
  # to the raw RC (safe — orchestrator still sees a failure); a false
  # match turns one failure code into another failure code (never into
  # success), so no green can be fabricated here.
  if grep -qiE 'IneligibleTierError|UNSUPPORTED_CLIENT|invalid_grant|authentication required|credentials? (rejected|invalid|expired|missing)|unauthorized|quota exceeded|rate.?limit|RESOURCE_EXHAUSTED|too many requests|error 429' "$LOG"; then
    echo "run_agy: exit=$RC reclassified as AUTH/QUOTA failure (exit 4) — likely missing/expired credentials or a rate limit. Re-auth: run 'agy' interactively once. model=$MODEL_LABEL effort=$EFFORT_LABEL log=$LOG" >&2
    if [ -n "$AGY_MODEL" ]; then
      echo "run_agy: --model $AGY_MODEL was given; an id this account cannot use can fail the same way — retry without --model before re-authenticating." >&2
    fi
    exit 4
  fi
  if [ "$RC" -eq 124 ] && [ ! -s "$LOG" ]; then
    # Ambiguous on purpose: agy --print buffers output, so ANY timeout
    # tends to leave an empty log — could be a slow task OR the
    # documented auth-expiry hang. Hint, but do NOT reclassify.
    echo "run_agy: timeout with an empty log — either the task outgrew ${SECS}s or agy is hanging on expired auth; check by running 'agy' interactively once." >&2
  fi
  echo "run_agy: exit=$RC model=$MODEL_LABEL effort=$EFFORT_LABEL log=$LOG (review the diff + run acceptance checks yourself before staging)"
  exit "$RC"
fi

# RC=0: enforce the result contract (F13 guard). SKILL.md puts the
# result file in agent hands; this is the wrapper-side existence check
# that design itself calls for.
if [ -n "$VERIFY_FILES" ]; then
  VF_IDX=0
  OLDIFS=$IFS
  IFS='
'
  # set -f: an unquoted for-list undergoes PATHNAME EXPANSION as well as
  # field-splitting — without this, a glob-shaped --verify-file argument
  # (e.g. result_*.md) could silently match decoy files in cwd and let
  # the anti-fabrication guard itself fabricate a PASS (reviewer-caught,
  # 2026-07-14, empirically reproduced).
  set -f
  for VF in $VERIFY_FILES; do
    IFS=$OLDIFS
    VF_IDX=$((VF_IDX + 1))
    case "$VF" in
      /*|[A-Za-z]:*) VF_PATH="$VF" ;;
      *) VF_PATH="${WS%/}/$VF" ;;
    esac
    if [ ! -s "$VF_PATH" ]; then
      echo "run_agy: VERIFY FAILED (exit 3) — agy exited 0 but expected output is missing or empty: $VF_PATH (model=$MODEL_LABEL effort=$EFFORT_LABEL)" >&2
      exit 3
    fi
    if [ -n "${VERIFY_TMPDIR:-}" ] && [ -f "$VERIFY_TMPDIR/$VF_IDX.pre" ]; then
      read -r _pre_sha _pre_sec _pre_nsec < "$VERIFY_TMPDIR/$VF_IDX.pre" || {
        _pre_sha=""; _pre_sec=0; _pre_nsec=0
      }
      _post_fp=$(fingerprint_file "$VF_PATH") || _post_fp=""
      _post_sha=""
      _post_sec=""
      _post_nsec=""
      if [ -n "$_post_fp" ]; then
        OLDIFS2=$IFS
        IFS=' '
        # shellcheck disable=SC2086
        set -- $_post_fp
        IFS=$OLDIFS2
        _post_sha="${1:-}"
        _post_sec="${2:-}"
        _post_nsec="${3:-}"
      fi
      if [ -z "$_post_sha" ]; then
        echo "run_agy: VERIFY FAILED (exit 3) — expected output was not updated by this run (stale pre-existing file): $VF_PATH (model=$MODEL_LABEL effort=$EFFORT_LABEL)" >&2
        exit 3
      fi
      if [ "$_post_sha" = "$_pre_sha" ]; then
        if [ "$_post_sec" -lt "$_pre_sec" ] || { [ "$_post_sec" -eq "$_pre_sec" ] && [ "$_post_nsec" -le "$_pre_nsec" ]; }; then
          echo "run_agy: VERIFY FAILED (exit 3) — expected output was not updated by this run (stale pre-existing file): $VF_PATH (model=$MODEL_LABEL effort=$EFFORT_LABEL)" >&2
          exit 3
        fi
      fi
    fi
    if [ -n "$VERIFY_SENTINEL" ] && ! grep -qF "$VERIFY_SENTINEL" "$VF_PATH"; then
      echo "run_agy: VERIFY FAILED (exit 3) — sentinel '$VERIFY_SENTINEL' not found in: $VF_PATH (model=$MODEL_LABEL effort=$EFFORT_LABEL)" >&2
      exit 3
    fi
    IFS='
'
  done
  set +f
  IFS=$OLDIFS
fi

if [ "$SCOPE_CHECK" -eq 1 ]; then
  set -- context check-scope --vault "$WS" --before-snapshot "$BEFORE_SNAP"
  if [ -n "$BASELINE_COMMIT" ]; then
    set -- "$@" --baseline-commit "$BASELINE_COMMIT"
  fi
  OLDIFS=$IFS
  IFS='
'
  set -f
  set -- "$@" --allowed
  for _p in $ALLOWED_PATHS; do
    set -- "$@" "$_p"
  done
  if [ -n "$EXPECTED_PATHS" ]; then
    set -- "$@" --expected
    for _p in $EXPECTED_PATHS; do
      set -- "$@" "$_p"
    done
  fi
  set +f
  IFS=$OLDIFS
  set -- "$@" --no-compile
  if ! "$RESEARCH_HUB_BIN" "$@"; then
    echo "run_agy: SCOPE CHECK FAILED (exit 3) — workspace changes violated allowed/expected scope (model=$MODEL_LABEL effort=$EFFORT_LABEL)" >&2
    exit 3
  fi
fi

echo "run_agy: exit=$RC model=$MODEL_LABEL effort=$EFFORT_LABEL log=$LOG (review the diff + run acceptance checks yourself before staging)"
exit "$RC"
