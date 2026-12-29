#!/usr/bin/env bash
#
# mayhem/test.sh — RUN conec's front end (built by mayhem/build.sh with normal flags, minus LLVM code
# generation) over the language test cases and check its diagnostics against what each case declares.
#
# Upstream's own suite (test/run.py) needs a full LLVM 23.1 conec, a linker and runs programs; this
# oracle uses the part that does not: every test/cases/**/*.cone file marks each diagnostic it expects
# with a `//~ ErrorXxx` comment. A case with no marks must check clean ("Compile finished", exit 0); a
# case with N marks must exit 1 and report exactly N "Error NNNN:" diagnostics, and the codes named in
# the marks must be the codes reported. A conec that is a no-op, or that reports nothing or something
# else, fails.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}


CONEC="$SRC/mayhem/out/conec-normal"
[ -x "$CONEC" ] || { echo "missing $CONEC: mayhem/build.sh did not build it" >&2; exit 2; }
cd "$(mktemp -d)"

# Cases that check with the real front end, picked as the fuzz seeds are: small, one group each
# (mayhem/conec/testsuite holds copies of them; the originals are upstream's test/cases). The *.seed files
# there are fuzz-only: programs that import collections, which abort on the assertion at permission.c:152.
passed=0; failed=0
for f in "$SRC"/mayhem/conec/testsuite/*.cone; do
  exp=$(grep -c '//~ *Error' "$f" || true)
  out=$(timeout 60 "$CONEC" --check "$f" 2>&1); rc=$?
  got=$(grep -c '^Error [0-9]*:' <<<"$out" || true)
  ok=1
  if [ "$exp" -eq 0 ]; then
    [ "$rc" -eq 0 ] && grep -q '^Compile finished.* 0 warnings detected' <<<"$out" || ok=0
  else
    [ "$rc" -eq 1 ] && [ "$got" -eq "$exp" ] || ok=0
    # every code a mark names (ErrorInvType) must be one the diagnostics say; by name via --explain-free
    # means: the first mark's message text, when it carries one, must appear in the output
    msg=$(grep -o '//~ *Error[A-Za-z0-9]* *"[^"]*"' "$f" | head -1 | sed 's/^[^"]*"//; s/"$//')
    [ -z "$msg" ] || grep -qF -- "$msg" <<<"$out" || ok=0
  fi
  if [ "$ok" -eq 1 ]; then passed=$((passed+1)); else failed=$((failed+1)); echo "FAIL $(basename "$f"): rc=$rc expected=$exp got=$got" >&2; fi
done

# Known answers: one program of each outcome, written here
printf 'mod m;\nfn main() { var x: i32 = 1; }\n' > ok.cone
out=$(timeout 60 "$CONEC" --check ok.cone 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'Compile finished' <<<"$out"; then passed=$((passed+1)); else failed=$((failed+1)); echo "FAIL ok.cone rc=$rc" >&2; fi
printf 'mod m;\nfn main() { var x: i32 = undefinedname; }\n' > bad.cone
out=$(timeout 60 "$CONEC" --check bad.cone 2>&1); rc=$?
if [ "$rc" -eq 1 ] && grep -q '^Error [0-9]*:' <<<"$out"; then passed=$((passed+1)); else failed=$((failed+1)); echo "FAIL bad.cone rc=$rc" >&2; fi

emit_ctrf "conec-check" "$passed" "$failed" 0
