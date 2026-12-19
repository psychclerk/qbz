#!/usr/bin/env bash
# Runs every example with the Rust implementation (console fallback) and the
# unit tests. Usage: rust/run_tests.sh
set -u
cd "$(dirname "$0")"

fail=0
cargo test --quiet || fail=1
cargo build --quiet || fail=1
BIN=target/debug/qbz

for f in ../examples/*.bas ../examples/modules/*.bas; do
    if out=$(QBZ_CONSOLE=1 "$BIN" run "$f" 2>&1 </dev/null); then
        echo "PASS  $f"
    else
        echo "FAIL  $f"
        echo "$out" | sed 's/^/      /'
        fail=1
    fi
done

if [ "$fail" -eq 0 ]; then
    echo "all example programs ran successfully (Rust implementation)"
else
    echo "some examples failed"
fi
exit $fail
