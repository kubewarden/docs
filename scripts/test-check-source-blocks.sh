#!/usr/bin/env bash
#
# Test scripts/check-source-blocks.sh with the files in
# scripts/testdata/source-blocks/.
#
# - good.adoc must give no problems.
# - bad.adoc must give exactly the problems in expected.txt.
# - enforce mode must exit with 1 on bad.adoc, report mode with 0.
#
# Usage: ./scripts/test-check-source-blocks.sh

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
check="$script_dir/check-source-blocks.sh"
data="$script_dir/testdata/source-blocks"
failures=0

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

cd "$data"

if out=$("$check" --format plain good.adoc); then
  [[ -z $out ]] || fail "good.adoc gives problems: $out"
else
  fail "good.adoc: exit code is not 0"
fi

out=$("$check" --format plain bad.adoc) && fail "bad.adoc: enforce mode exits with 0"
if ! diff -u expected.txt <(printf '%s\n' "$out"); then
  fail "bad.adoc: the problems are different from expected.txt"
fi

"$check" --mode report bad.adoc >/dev/null || fail "bad.adoc: report mode does not exit with 0"

rc=0
"$check" --mode >/dev/null 2>&1 || rc=$?
((rc == 2)) || fail "--mode without value: expected exit code 2, got $rc"

if ((failures)); then
  echo "$failures test(s) failed"
  exit 1
fi
echo "All tests passed"
