All 10 calls and the three largest N are measured. Every test passes, including the checks on each setup. Nothing in `foundry/src` was touched, and nothing was committed or pushed.

**Test file:** `/tmp/claude-0/-home-claude/6778e85f-ca4a-5cdb-b99b-58cf23b68ec7/scratchpad/again/foundry/test/IndependentGasLimit.t.sol` (untracked)

**Run from `foundry/`:**
`~/loop-tools/forge test --use ~/loop-tools/solc --offline --isolate --gas-limit 1000000000000000 --match-contract IndependentGasLimit -vv`
- Both `--isolate` and the large `--gas-limit` are needed.
- The `largest*` tests take their range from the env variables `FROM` and `TO`.

**Method**
- I bisected to the exact gas unit on the real call, each try as its own transaction from the same snapshot.
- Limit = call gas + 21,000. A probe contract gave 999,288 gas left at entry from 1,000,000 call gas with 576 of calldata. So calldata is charged inside the call gas, and the 21,000 comes on top. A repeated storage read in the next transaction was cold again.
- I did not replay anything on a live node such as anvil.

## Smallest gas limit

| # | Call | N=100 | N=500 | N=2000 |
|---|---|---|---|---|
| 1 | createAuditorsBatches | 14159891 (see below) | 37758426 | 39447612 |
| 2 | setTestDataAssignedFlag | 121901 | 274795 | 274795 |
| 3 | closeLMsubmissionsEvaluation, 1 of 3 yes | 8004408 | 24161309 | 24161309 |
| 4 | autoCreateTier1AndTier2 | 11777089 | 31143512 | 35355912 |
| 5 | finalizeT1Aggregation, all different | 5637860 | 16966488 | 16966488 |
| 6 | releaseGIRegistrationSlots | 6874713 | 6874713 | 6874713 |
| 7 | slashAuditors, no past, S3 off | 14106045 | 42512581 | – |
| 8 | slashAuditors, past, S3 on, late unstake | 18205811 | 54952712 | – |
| 9 | slashAggregators, no past | 6244923 | 18165704 | – |
| 10 | slashAggregators, past, late unstake | 7414247 | 21634204 | – |

**Gas used after refunds, for comparison (this is not the limit)**

| # | N=100 | N=500 |
|---|---|---|
| 6 | 5456766 | 5456766 |
| 7 | 13890464 | 41853148 |
| 8 | 14338495 | 43276679 |
| 9 | 5918523 | 17205704 |
| 10 | 5931398 | 17307364 |

**Call 1 at N=100 depends on who unstakes.** All three cases end with exactly 99 active auditors and 33 batches:

| Who left | Limit |
|---|---|
| The 201 whom the shuffle would not have drawn (no seat needs refilling) | 13796654 |
| The 201 who registered last, regardless of the draw (used in the table) | 14159891 |
| All 99 drawn auditors plus 102 others (close to the worst case, not proven to be the maximum) | 14167754 |
| Nobody left (reference) | 13814215 |

**Calls 8 and 10 depend slightly on pending stake.** The table uses 5 DIN active + 5 DIN pending, so a 10 DIN slash empties the person. With 5 active + 25 pending at N=100, call 8 is 18169392 and call 10 is 7294431.

## Largest N that fits in 16,777,216 (300 auditors)

| Call | Largest N | Limit there | Next N |
|---|---|---|---|
| 1, last-registered left | **121** | 16607116 | 122: 16909125 |
| 1, drawn auditors left | **121** | 16620637 | 122: 16922908 |
| 1, only undrawn people left | **124** | 16633016 | 125: 16939675 |
| 7 | **118** | 16649907 | 119: 17063337 |
| 8 | **91** | 16560431 | 92: 17084289 |

I tested every N from 118 to 130 for call 1, 110 to 126 for call 7, and 60 to 96 for call 8. Cost never falls as N rises within those ranges. It jumps when N mod 3 = 2, because a 2-update batch is then added.

## Setup checks
- **Batches:** N=100 gives 33 audit batches with 1 update left over. N=500 and N=2000 give 100.
- **Call 3:** 297 scores over 99 updates at N=100, and 900 over 300 at N=500 and N=2000. None were approved. Scores were 90, 75, 60 in seat order, and the yes vote came from the first seat.
- **Call 4:** 99 updates approved at N=100, giving 33 T1 batches + T2. At N=500 and N=2000, 300 approved, giving 100 T1 batches and no T2.
- **Call 6:** all 600 registration counters went from 1 to 0.
- **Call 7:** 99 people (N=100) and 300 people (N=500) were slashed 3 DIN each, with no escalations.
- **Call 8:** the same 99 and 300 were all escalated and jailed. Each had exactly 2+2+1 earlier slashes, 5 in total, and was active again at 10 DIN before the round.
- **Call 9:** 68 slashes at N=100 (34 batches including T2) and 200 at N=500. Half were partial for not submitting, half full for a wrong result.
- **Call 10:** the same 68 and 200, of which 34 and 100 were escalated and jailed.

## What surprised me
1. **Refunds make receipts misleading for 6, 8, 9 and 10.** Call 8 at N=100 uses 14.34M on the receipt, which looks safe, but needs an 18.21M limit, which is over 16,777,216. Call 8 needs about 27% more than the receipt shows, 6 about 26%, 10 about 25%, and 9 about 5.5%.
2. **Call 5 is just over the cap at 100 batches:** 16966488 against 16777216. Of the ten, only calls 2 and 6 fit at N=500.
3. **At N≥500 with everything approved, there is no T2 batch.** The 100 T1 batches take all 300 aggregators. finalizeT2Aggregation then succeeds with nothing to do, so the round finishes without a combined T2 model. This also means 9 and 10 at N=500 contain no T2 slashes.
4. **In 9 and 10, the person with a different result never escalates, even with a past.** That path uses `slash`, not `slashPartial`, so only the missing person is jailed.

## Choices you may want to compare
- **Past slashes:** they used GI number 1 (the current GI) and the same block time, so all are inside both windows. Two other slasher contracts made them, 2+1.
- **Call 9 and 10 order:** the missing person always sits in the third seat. I did not test other orders.
- **Treasury balance:** it is zero before the first slash in 7 and 9, which should add about 17k gas once.
- **Commits in 7 and 8:** auditors did commit a score for the last update, but never revealed it.
