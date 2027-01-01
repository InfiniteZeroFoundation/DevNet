#!/usr/bin/env bash
# Do the known-broken tests still fail, each under its own issue number?
# It can't tell two causes with the same number apart.
# A test that passes means a problem may be fixed: update RULES.md.
# A test that fails without its rule number means the test itself is broken.
set -uo pipefail
cd "$(git rev-parse --show-toplevel)/foundry"
export PATH="${LOOP_TOOLS:-$HOME/loop-tools}:$PATH"
solc=(); [ -x "${LOOP_TOOLS:-$HOME/loop-tools}/solc" ] && solc=(--use "${LOOP_TOOLS:-$HOME/loop-tools}/solc" --offline)
out="$(forge test "${solc[@]}" --match-path 'test/system/*' --match-contract KnownBroken 2>&1)"
want="$(grep -c 'function test_' <(sed -n '/^contract KnownBrokenTest/,$p' test/system/KnownBroken.t.sol))"
lines="$(grep -E '^\[(PASS|FAIL)' <<<"$out" | sort -u)"
# The issue number in the message must be the one in the test's name.
good="$(sed -nE 's/^\[FAIL: R[0-9]+ #([0-9]+): .*\] test_([0-9]+)_.*/\1 \2/p' <<<"$lines" | awk '$1==$2' | wc -l)"
echo "$lines"
if [ "$good" = "$want" ]; then echo "OK    all $want still fail, each under its own issue number"; exit 0; fi
echo "LOOK  $good of $want fail as expected"; exit 1
