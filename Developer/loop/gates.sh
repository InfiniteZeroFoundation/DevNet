#!/usr/bin/env bash
# The hard gates. Every line must say PASS. No agent may overrule a FAIL.
#   gates.sh            all gates
#   gates.sh --quick    contracts only, while building
set -uo pipefail
ROOT="$(git rev-parse --show-toplevel)"; TOOLS="${LOOP_TOOLS:-$HOME/loop-tools}"; OUT="${LOOP_OUT:-/tmp/loop-gates}"
mkdir -p "$OUT"; export PATH="$TOOLS/venv/bin:$TOOLS:$PATH"; bad=0
gate(){ local n="$1"; shift; if ( cd "$ROOT" && "$@" ) >"$OUT/$n.log" 2>&1; then echo "PASS  $n"; else echo "FAIL  $n   (see $OUT/$n.log)"; bad=1; fi; }
F="--use $TOOLS/solc --offline"
# Always from clean: files left from an earlier build make the upgrade-safety tests fail.
gate contracts-build   bash -c "cd foundry && rm -rf out cache && forge build $F"
gate contract-size     bash -c "cd foundry && python3 ../.github/scripts/contract_size_gate.py"
# Until Abraham clears the pause, no contract may differ from the team's code.
[ "${PAUSE_CLEARED:-}" = yes ] || gate contracts-unchanged bash -c 'git diff --quiet "$(git merge-base origin/develop HEAD)" -- foundry/src hardhat/contracts'
gate abi-in-sync       bash -c "python3 indexer-nest/spike/sync-abis.py --check && python3 .github/scripts/check_task_artifacts.py"
gate contracts-tests   bash -c "cd foundry && forge test $F --no-match-path 'test/system/*'"
if [ -d "$ROOT/foundry/test/system" ]; then
  gate living-test     env FOUNDRY_INVARIANT_RUNS="${LIVING_RUNS:-256}" bash -c "cd foundry && forge test $F --match-path 'test/system/*' --no-match-contract KnownBroken"
else
  echo "SKIP  living-test   (not built yet)"
fi
if [ "${1:-}" != "--quick" ]; then
  gate hardhat-tests   bash -c "cd hardhat && npx hardhat compile && npx hardhat test"
  # The project's own lock check can't reach PyPI from this machine, so the loop may not change dependencies at all.
  gate deps-unchanged  git diff --quiet origin/develop -- pyproject.toml requirements foundry/package-lock.json hardhat/package-lock.json
  gate dependencies    bash -c "uv pip check --python $TOOLS/venv/bin/python && python .github/scripts/check_runtime_lock.py"
  gate python-lint     python .github/scripts/ruff_check.py "$OUT/ruff.json"
  gate python-tests    python -m pytest -m "not integration" -q
  gate doc-links       python .github/scripts/check_doc_links.py Documentation
fi
exit $bad
