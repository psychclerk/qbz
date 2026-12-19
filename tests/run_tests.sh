#!/usr/bin/env bash
# Runs every example and reports pass/fail. Usage: ./tests/run_tests.sh
set -u
cd "$(dirname "$0")/.."

BIN=zig-out/bin/qbz
if [ ! -x "$BIN" ]; then
    echo "building..."
    zig build || exit 1
fi

fail=0
for f in examples/*.bas examples/modules/*.bas; do
    if out=$("$BIN" run "$f" 2>&1); then
        echo "PASS  $f"
    else
        echo "FAIL  $f"
        echo "$out" | sed 's/^/      /'
        fail=1
    fi
done

if [ "$fail" -eq 0 ]; then
    echo "all example programs ran successfully"
else
    echo "some examples failed"
fi
exit $fail
