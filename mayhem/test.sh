#!/usr/bin/env bash
#
# mayhem/test.sh — RUN every upstream hybridse gtest suite that mayhem/build.sh built with normal
# flags (the add_test set of hybridse/src/CMakeLists.txt, which upstream CI runs via ctest): parser,
# planner, passes, codegen, udf, vm/engine and codec tests, all with asserted values), plus
# upstream's src/codec/codec_test (row-view's code) and src/codec/sql_rpc_row_codec_test (rpc-row's code). exit 0 = pass. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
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

# Counts come from each binary's gtest XML report (root <testsuites tests= failures= errors=
# disabled= skipped=>). A binary that is missing, crashes or writes no report counts as failed.
# Run like ctest does (cwd = hybridse's test directory), with SQL_CASE_BASE_DIR at the repo root as
# upstream's `make hybridse-test` sets it (the yaml cases under cases/).
BT="$SRC/mayhem/build-test/hybridse/src"
LIST="$SRC/mayhem/build-test/mayhem-tests.txt"
export SQL_CASE_BASE_DIR="$SRC"
OUT="$(mktemp -d)"
passed=0; failed=0; skipped=0
if [ ! -s "$LIST" ]; then echo "MISSING test list $LIST (build.sh should have written it)" >&2; failed=1; fi
mapfile -t TESTS < <(cat "$LIST" 2>/dev/null)
for t in "${TESTS[@]}"; do
  bin="$SRC/mayhem/build-test/$t"; name="$(basename "$t")"; xml="$OUT/$name.xml"
  if [ ! -x "$bin" ]; then echo "MISSING test runner $bin (build.sh should have built it)" >&2; failed=$((failed+1)); continue; fi
  (cd "$BT" && "$bin" --gtest_output="xml:$xml") > "$OUT/$name.log" 2>&1
  rc=$?
  tail -n 3 "$OUT/$name.log"; grep -F "[  FAILED  ]" "$OUT/$name.log" | head -n 20
  root="$(grep -m1 -o '<testsuites [^>]*>' "$xml" 2>/dev/null || true)"
  if [ -z "$root" ]; then echo "$name: no gtest report (rc=$rc)" >&2; failed=$((failed+1)); continue; fi
  attr() { echo "$root" | sed -n "s/.* $1=\"\([0-9]*\)\".*/\1/p"; }
  n=$(attr tests); f=$(attr failures); e=$(attr errors); d=$(attr disabled); s=$(attr skipped)
  n=${n:-0}; f=${f:-0}; e=${e:-0}; d=${d:-0}; s=${s:-0}
  bad=$((f+e)); skip=$((d+s)); ok=$((n-bad-s-d))  # gtest's tests= counts disabled tests too
  [ "$ok" -lt 0 ] && ok=0
  if [ "$rc" -ne 0 ] && [ "$bad" -eq 0 ]; then bad=1; fi
  if [ "$n" -eq 0 ]; then bad=$((bad+1)); fi
  passed=$((passed+ok)); failed=$((failed+bad)); skipped=$((skipped+skip))
  echo "$name: tests=$n passed=$ok failed=$bad skipped=$skip rc=$rc"
done
rm -rf "$OUT"
emit_ctrf "gtest" "$passed" "$failed" "$skipped"
