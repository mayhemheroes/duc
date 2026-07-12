#!/usr/bin/env bash
#
# mayhem/test.sh — RUN duc's existing upstream functional test suite (the repo-root ./test.sh, already
# possible because mayhem/build.sh built the normal ./duc CLI) and report a CTRF summary.
#
# The upstream ./test.sh is a behavioral known-answer suite: it indexes a generated directory tree and
# asserts the EXACT report ("Indexed 77 files and 47 directories, (91869B apparent, ...)"), the md5sum
# of `duc ls -aR`, and the DB-backend type detection. A program neutered to exit(0) produces none of
# that output, so those assertions fail — this oracle is behavioral, not exit-code-only.
#
# This script only RUNS the pre-built suite and maps its per-check "ok"/"failed" markers to CTRF counts.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "$SRC"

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

if [ ! -x ./duc ]; then
  echo "test.sh: ./duc not built (mayhem/build.sh should have produced it)" >&2
  emit_ctrf "duc-testsuite" 0 3
  exit 1
fi

# The upstream suite has three named checks: the index report, the `duc ls -aR` md5sum, and DB-type
# detection. Run it and count the pass markers it prints. It exits non-zero (and stops early) on the
# first hard failure, so derive counts from the markers rather than the exit code alone.
out="$(sh ./test.sh 2>&1)"
echo "$out"

report_ok=0;  echo "$out" | grep -q '^report: ok'   && report_ok=1
md5_ok=0;     echo "$out" | grep -q '^md5sum: ok'   && md5_ok=1
dbtype_ok=0;  echo "$out" | grep -q '^DB Types: ok' && dbtype_ok=1

passed=$(( report_ok + md5_ok + dbtype_ok ))
failed=$(( 3 - passed ))

emit_ctrf "duc-testsuite" "$passed" "$failed"
