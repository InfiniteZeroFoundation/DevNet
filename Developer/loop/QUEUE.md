# Queue

Status: `waiting` · `working` · `proven` · `not proven` · `needs full round` · `needs a decision` · `needs design` · `stuck` · `skipped (owner is on it)`

## Step 1: rounds always finish (current step)

| # | Piece | Issue | Needs | Status | Done means |
|---|---|---|---|---|---|
| 1 | **Pilot.** Measure every call that loops over people or batches against the limit of 16,777,216 gas for one transaction | #402, #78 | nothing | waiting | A table for 100, 500, 1,000, 2,000 and 10,000 submissions, from a test anyone can run. Each call is measured as its own transaction (`forge test --isolate`), with 300 auditors and 300 aggregators, worst case, including the base cost. Sizes that can't run say "not measured". Measuring only: no contract change |
| 2 | Prove the starting point: a whole round on GitHub, on `loop/testnet` | #228 | nothing | waiting | The Full GI check passes, with a link to the run. If it can't be started from here, say so |
| 3 | Map every way a round can stall | #222, #440, #431 | nothing | waiting | One contract test each for a missing aggregator, a missing auditor, too few accepted updates and a silent model owner, plus any others found, showing exactly where the round stops. Tests only: no fixes. Only cases already public in those issues are pushed |
| | **PAUSE.** Pieces 1 to 3 only measure and test. Abraham and the team look before any contract is changed | | | | |
| 4 | Room for the fixes: contract size | #201 part A | nothing | waiting | At least 2,048 bytes to spare in both task contracts, same behavior, same storage layout |
| 5 | A stuck round can be ended by anyone after a timeout | #222 | 3, 4, and design PR #337 merged | needs design | The timeout policy is decided. The rest is built only as the merged design says |
| 6 | A round can't finish without producing a model | #431 | 5, and a decision | needs a decision | Question: keep three places for the final combining step, and what should happen when they can't be filled? |
| 7 | What stands when no two aggregators agree | #433 | 5, and a decision | needs a decision | Question: the white paper (section 5.1) and the issue disagree. The paper lets the most-revealed result stand, with ties going by random order. The issue wants at least two to match |
| 8 | A round with fewer than three accepted updates closes normally | #440 | 4, and a decision | needs a decision | Question: carry the last model forward, and who gets the aggregators' share? |
| 9 | Nobody can use up a model's future issuance early | #238 | owner | skipped (owner is on it) | Assigned to Abidoyesimze. Note it in `REVIEW.md` |

**The step is finished when** a round either completes or can be ended in every case mapped in piece 3, each shown by a test, and a whole round passes on GitHub.

**Reference files for this step**

- Pieces 1 and 3: Optimism, `packages/contracts-bedrock/test/invariants/FaultDisputeGame.t.sol` and `test/dispute/FaultDisputeGame.t.sol`, at `107f14f685e73365880828d383bc8918b7d004ce`
- Pieces 4 to 8: Optimism, `packages/contracts-bedrock/src/dispute/FaultDisputeGame.sol` (it has clocks and a way to end every game), same version
- Penalties, in later steps: EigenLayer, `src/test/unit/AllocationManagerUnit.t.sol`, at `29b57bf1010366d840b55213634efe72f66b6358`

## Later steps (each needs Abraham's yes)

2. **The result is right and fair:** #432, #441, #194, #442, #455
3. **It can't be cheaply broken:** #434, #435, #404, #401, #410, #154
4. **A stranger can run it:** #350, #282, #446, #349, #352
5. **The rehearsal on a real test network:** #284, #155, #167. People do this one: it needs keys, decisions and a live network.
