# Queue

Status: `waiting` · `working` · `proven` · `not proven` · `needs full round` · `needs a decision` · `needs design` · `stuck` · `skipped (owner is on it)`

## Step 1: rounds always finish (current step)

**These change no contract, so they can start now**

| # | Piece | Issue | Needs | Status | Done means |
|---|---|---|---|---|---|
| 1 | **The living test.** A practice version of the whole network, with honest, missing and cheating players in random order, and 8 to 12 rules that must always hold | #154, #36 | nothing | proven ([story](workings/154-living-test/story.md)) | Rules listed in `system/RULES.md` as `holds`, `broken` or `mapped`. Most random runs reach the end of a round. Planted bugs in different contracts are caught. Already known problems show up as `broken`: #222, #440, #431, #441, #238 |
| 2 | Measure every call that loops over people or batches against the limit of 16,777,216 gas for one transaction | #402, #78 | nothing | proven ([story](workings/402-gas-limits/story.md)) | A table for 100, 500, 1,000, 2,000 and 10,000 submissions, from a test anyone can run. Each call is its own transaction (`forge test --isolate`), with 300 auditors and 300 aggregators, worst case, including the base cost. Sizes that can't run say "not measured" |
| 3 | A whole round on GitHub, on `loop/testnet` | #228 | nothing | waiting | The Full GI check passes, with a link to the run. If it can't be started from here, say so |
| 4 | A whole round that isn't perfect: one missing aggregator and one dispute, through the real command-line tool | #228, #154 | 3 | waiting | A test in `tests/dincli/` that passes in the same check, or fails and shows exactly where |
| 4c | The findings held on 1 January, now public: list them in `system/RULES.md` and add their tests to `KnownBroken` | #471, #472, #473, #474 | nothing | waiting | Each has a row under Broken and a test that fails today under its own issue number |
| 4b | Held for Abraham (30 December) | | Abraham | stuck | Abraham says what to do with it |

**PAUSE: contract changes start here.** Abraham and the team look first. Until this is cleared, the loop keeps working on pieces that change no contract.

| # | Piece | Issue | Needs | Status | Done means |
|---|---|---|---|---|---|
| 5 | Room for the fixes: contract size | #201 part A | 1 | waiting | At least 2,048 bytes to spare in both task contracts, same behavior, same storage layout |
| 6 | A stuck round can be ended by anyone after a timeout | #222 | 1, 5 | waiting | The timeout policy is decided and its design, `Developer/design/gi-abort.md`, was merged on 31 December. Its header still says it must be recorded in `MECHANISM_DESIGN.md` before contract work. The rest is built only as the merged design says. Validators' places, the payment pool, issuance and the next round's software all still work after an early stop |
| 6b | A ban during a round doesn't stop it from ending | #470 | a decision | needs a decision | Question: for someone banned, skip the jail, keep it for later, or only change the instructions? |
| 7 | A round can't finish without producing a model | #431 | 6, and a decision | needs a decision | Question: keep three places for the final combining step, and what should happen when they can't be filled? |
| 8 | What stands when no two aggregators agree | #433 | 6, and a decision | needs a decision | Question: the white paper (section 5.1) and the issue disagree. The paper lets the most-revealed result stand, with ties going by random order. The issue wants at least two to match |
| 9 | A round with fewer than three accepted updates closes normally | #440 | 5, and a decision | needs a decision | Question: carry the last model forward, and who gets the aggregators' share? |
| 10 | Nobody can use up a model's future issuance early | #238 | owner | skipped (owner is on it) | Assigned to Abidoyesimze |
| 11 | Growing: many rounds, in groups and tiers | #402 | Abraham and Umer | needs design | Abraham said on 2 January 2027 that millions of devices take part over many rounds, not in one. The [proposal](https://github.com/InfiniteZeroFoundation/DevNet/blob/loop/402-many-rounds/Developer/design/many-rounds.md) lists four open decisions. Nothing is built until the design is agreed and recorded in `MECHANISM_DESIGN.md` |

**When a night has nothing else to do:** turn a `mapped` rule into a test, or write a one-page decision note for #431, #433, #440 or #155.

**The step is finished when** no rule about rounds finishing is `broken`, and a whole round passes on GitHub, perfect and not perfect.

**Files to learn careful work from** (their craft, never their design)

- Tests of a process with steps and time limits: Optimism, `packages/contracts-bedrock/test/dispute/FaultDisputeGame.t.sol`, at `107f14f685e73365880828d383bc8918b7d004ce`
- Always-true checks: Optimism, `packages/contracts-bedrock/test/invariants/`, same version
- A whole system tested with random steps: EigenLayer, `src/test/integration/README.md`, at `29b57bf1010366d840b55213634efe72f66b6358`

## Later steps (each needs Abraham's yes)

2. **The result is right and fair:** #432, #441, #194, #442, #455
3. **It can't be cheaply broken:** #434, #435, #404, #401, #410, #154
4. **A stranger can run it:** #350, #282, #446, #349, #352
5. **The rehearsal on a real test network:** #284, #155, #167. People do this one: it needs keys, decisions and a live network.
