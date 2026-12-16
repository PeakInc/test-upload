#!/usr/bin/env bash
# Runs upload.sh against a stand-in for the peak CLI and checks what the step would do: its exit code, its warnings
# and how long it took. No network: the stand-in sits where upload.sh would have installed the CLI.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
version=$(sed -n 's/^VERSION=//p' "$here/upload.sh")
root=$(mktemp -d)
mkdir -p "$root/rt/peak-cli-$version" "$root/work"
cd "$root/work" && touch a.xml cov.info
failed=0

stub() { printf '#!/bin/bash\n%s\n' "$1" >"$root/rt/peak-cli-$version/peak"; chmod +x "$root/rt/peak-cli-$version/peak"; }
# check <name> <want exit> <most seconds> <warning pattern, or - for none> -- VAR=value...
check() {
  local name=$1 want=$2 most=$3 pattern=$4 t0=$SECONDS code took warnings
  shift 5
  env -i PATH="$PATH" HOME="${HOME:-/tmp}" RUNNER_TEMP="$root/rt" "$@" bash "$here/upload.sh" >"$root/out" 2>&1
  code=$?
  took=$((SECONDS - t0))
  warnings=$(grep -c '^::warning::' "$root/out" || true)
  if [ "$code" != "$want" ] || [ "$took" -gt "$most" ] ||
    { [ "$pattern" = - ] && [ "$warnings" != 0 ]; } ||
    { [ "$pattern" != - ] && ! grep -Eq "^::warning::.*($pattern)" "$root/out"; }; then
    echo "FAIL $name: exit $code (want $want), $took s (at most $most), $warnings warnings"
    sed 's/^/    /' "$root/out"
    failed=1
  else
    echo "ok   $name ($took s)"
  fi
}

stub 'sleep 60'
check 'a hung upload is stopped at the budget' 0 8 'tests upload stopped after 2 s' -- INPUT_FILES=a.xml INPUT_UPLOAD_TIMEOUT=2
check 'coverage is skipped once the budget is spent' 0 8 'coverage upload skipped' -- INPUT_FILES=a.xml INPUT_COVERAGE=cov.info INPUT_UPLOAD_TIMEOUT=2
stub 'echo "a.xml: Too many requests. Try again shortly." >&2; exit 1'
check 'a refused upload warns and does not fail the step' 0 5 'tests upload failed: a.xml: Too many requests' -- INPUT_FILES=a.xml
stub 'echo "a.xml: 10 tests"'
check 'a good upload says nothing' 0 5 - -- INPUT_FILES=a.xml INPUT_COVERAGE=cov.info
check 'a budget that is not a number is the default' 0 5 - -- INPUT_FILES=a.xml INPUT_UPLOAD_TIMEOUT=soon
stub 'if [ "$1 $2" = "tests run" ]; then exit 3; fi; sleep 60'
check 'the step keeps the tests exit code when the upload is stopped' 3 8 'tests upload stopped after 1 s' -- INPUT_FILES=a.xml INPUT_RUN=true INPUT_UPLOAD_TIMEOUT=1

rm -rf "$root"
exit "$failed"
