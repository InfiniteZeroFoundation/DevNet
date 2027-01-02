**Verdict.** The measuring is sound, and every printed number reproduces. The "worst case" claim does not hold for `slashAuditors`, `slashAggregators` or `revealAuditScore`. As a result the "91 to 121" range, the "cap at 91" advice and the "90 of each + 2,000 updates fits everywhere" example are all wrong. The page also hides a non-default setting behind its worst rows, and it misses one batch-looping call.

Proof tests: `/tmp/claude-0/-home-claude/6778e85f-ca4a-5cdb-b99b-58cf23b68ec7/scratchpad/worst/foundry/test/GasBeat.t.sol`. It is an untracked scratch file that reuses the page's own `_limitNeeded`. With my copy of the page's past it gives exactly the page's 18,171,875, so the numbers compare directly.

Run one with: `N=100 PAST=2 forge test --match-contract GasBeat --match-test test_slash -vv` (PAST: 0 none, 1 the page's, 2 mine; `AUD=false` for aggregators).

The limit is 16.777M. "S3" is `s3SlashingEnabled`, a model-owner switch that is **off by default**. "Unstaked" means people called `unstake` after their work was done.

## Findings, most serious first

### 1. There is a more expensive past than "everyone has missed before"; the cap of 91 is not safe
The past I used:
- The auditor was jailed once because of *other* models, served the 7 days and called `reactivate()`.
- They then missed 5 times in other models within 7 days (2+2+1).
- They have never missed in this model.

The next miss triggers the global rule (6 in 7 days). It costs more because this model's list is empty and its `_partialSlashEpoch` is still 0, so more storage slots go from zero to non-zero. Jail and reactivation are really executed in the test. Like the page's own test, the earlier misses are made by impersonating the model contracts.

| `slashAuditors`, S3 on + unstaked | page | mine | |
|---|---|---|---|
| 100 updates | 18.17 | **19.22** | +5.8% |
| 500 updates | 54.84 | **58.00** | +5.8% |
| 91 updates (page: "largest that fits") | 16.53 | **17.48, doesn't fit** | |
| 2,000 updates, 90 validators (page: "fit everywhere") | 16.53 | **17.48, doesn't fit** | |

- The real edge with this past is **85 updates fits (16.33), 86 doesn't (16.88)**.
- `slashAggregators` at 100 updates: 7.30 → **7.65** (+4.8%). At 500: 21.30 → **22.33** (+4.8%).

### 2. The page's own past gets more expensive with time
With exactly the page's past (two misses here, three elsewhere), if some or all of the misses are over 7 days old at punishment, old entries are trimmed first and the jail still happens.
- 100 updates: **19.00 to 19.08** against 18.17 (+4.6% to +5.0%).
- So "wait for the past to expire" makes it worse. At 92 updates, waiting 8 days moved it from 17.06 to 17.88.

### 3. "All for the first time: 121 updates fit" is false
Nobody needs a past. At 121 updates:

| | gas (M) | |
|---|---|---|
| page's setup (S3 off, nobody unstaked) | 16.73 | fits |
| auditors unstaked, **default settings** (1 DIN left active, so the penalty hits both pots) | **17.09** | doesn't fit |
| S3 on | **17.86** | doesn't fit |
| both | **18.22** (+8.9%) | doesn't fit |

- Default settings + unstaked: 118 updates fits (16.66); I did not measure 119 or 120.
- S3 on + unstaked: **109 fits (16.41), 110 doesn't (16.83)**.
- With both switched on, the range is **85 to 109**, not "91 to 121".
- `slashAggregators` "first time" has the same gap: 17.61 → 18.19 (+3.3%) at 297 updates, which costs the same as the 500 column.

### 4. The "worst" rows silently use a non-default setting
The test calls `ta.setS3SlashingEnabled(true)` and unstakes 80 DIN in the "worst" plays only. The page mentions neither. A reader will think the only difference between the two `slashAuditors` rows is the past. The two rows, and the two ends of "91 to 121", are not comparable.

With S3 off (default) and everyone unstaked:
- the page's past fits up to 97 updates (16.72), and 98 doesn't (17.23)
- my past fits up to 91 (16.64), and 92 doesn't (17.17)

So 91 is right for default settings only, by coincidence, and with 0.8% to spare rather than 1.5%.

### 5. "A round that stops this way has no way out yet" is too strong
I measured these working:
- **Stuck at punishing, 91 updates, my past, S3 on:** 17.48. The model owner turns S3 off → 16.64, fits. The page's own first failure (92 updates, 17.06) → **16.20, fits**.
- **Stuck at punishing, 100 updates:** the platform owner calls `setS5GlobalParams(0,0)` → 12.55, fits (S3 still on).
- **Stuck at the audit draw, 500 updates:** 37.78. If 201 of 300 auditors unstake first, the contract makes only 33 batches → **14.59, fits**.
- **Stuck at the audit draw, 130 updates:** 17.36 → 16.27 after 183 leave.

These are awkward and need cooperation, but they exist. Better wording: "no good way out".

### 6. `revealAuditScore` is not the worst case
The page says 0.17 (173,608). The first reveal of a round costs **199,781** (+15%), because the auditor's and the round's weight counters are both still zero. An auditor's own first reveal that is also the third vote costs 193,208 (+11%). The test only measures each auditor's last update. This is harmless against the limit.

### 7. Calls missing from the page
- **`reassignAuditTestDataset`** is state-changing and loops over a batch through `_storeTestData`. I measured **0.48M** when the first assignment was empty, so it fits. It belongs in the second table.
- **`DinFairLaunchDistributor.claim`** loops over a caller-supplied Merkle proof inside OpenZeppelin. It grows with the log of the number of recipients. Not measured; worth one line.
- **`assignAuditTestDataset` / `reassignAuditTestDataset`** are not bounded by the contract. `testDataCID` and each key are `bytes` of any length. 0.50 is for the sizes the comments describe, and only the owner can inflate it.

### 8. The cost depends on platform settings, which the page doesn't say
The S5 thresholds set how long each person's list can grow, and the setter has no upper limit. Making the rule *milder* with `setS5GlobalParams(30 days, 12)`, for people with 11 earlier misses, raises 100 updates to **21.92** (+20.6%). With S3 off and nobody unstaked it is already 20.70. Any cap is only valid for the S5 settings it was measured with.

### 9. Small points
- The test fails only beyond 5% drift, while the page's spare room is 1% to 1.5%. The edge tests do catch a crossing at 91/92 and 121/122, but nothing guards the "90 of each, 2,000 updates" claim.
- `_givePast` records two earlier misses in this model at GI 1 while the current round is GI 1. That can't happen for real, but the gas is the same.
- With an unset slash treasury, 19.22 becomes 19.33 (+0.6%). `DeployPlatform` sets it, so this only matters on deployments that don't.

## Is the measuring sound? Yes
- **Base cost:** `isolate` charges it properly. A 0→1 write needs 43,466 = 21,000 + call data + the write.
- **Cold storage:** storage is cold and "original values" are reset between calls. 1→0 and then 0→1 costs the full 43,466 again, and after a snapshot revert the results are the same.
- **`resetGasMetering`:** it does not leak into the measured call.
- **Binary search:** it is valid. No path in these calls branches on remaining gas or catches a failed inner call, so more gas never changes the outcome. The 0.1% precision claim holds.
- **EVM version:** tests run as `cancun`, not the chain's current rules. I saw nothing in these calls that would change, but did not test it.

## Numbers checked
- All 19 tests pass, and every value equals the recorded one. All table roundings are right.
- I re-ran 60 validators at 10,000 updates (22.03), 90 validators at 2,000 (16.53 with the page's past), and `slashAuditors` with a past at 1,000 and 10,000 (54.84). All match.
- At 60 validators and 10,000 updates, `autoCreateTier1AndTier2` is worse than the call the page quotes: **33.97** against 22.03.
- Not checked, because they need the network: the 16,777,216 rule on OP Sepolia, the exemption for transactions sent from Ethereum, and the linked issues' contents.

## Every loop in `foundry/src`
- **Coordinator and auditor contracts:** all loops belong to calls on the page, except `reassignAuditTestDataset`.
- **`DinValidatorStake` list loops:** reached only through the punishing calls.
- **View-only, don't count:** `DinEmission.emissionAtEpoch`, `getDINtaskAuditors`, `getClientModels`, `getPartialSlashGIs/Times`. `approvedModelIndexes` is also a view, but the aggregation draw calls it and it is included there.
- **No loops:** `endGI`/`settleRewards`, `claimReward`, registration, submitting, committing, and opening or closing test-data disputes.

## Tried, did not beat the page by 2%
- **Audit draw:** choosing exactly which auditors leave (seat holders gone, only the end of the reserve stays): 14.17 against 14.16, and 16.63 against 16.61 at 121. The 121/122 edge holds.
- **Aggregation draw:** spare aggregators leaving is slightly cheaper (11.75 against 11.78).
- **99 batches + T2 against 100 batches**, for `slashAggregators`: identical (17.61).
- **Updates mod 3:** only shifts the edge by one or two updates.
- **Treasury unset:** +0.6%.
- **By reading the code only, not run:** closing the evaluation (one yes vote, descending scores is already the dearest), T1 finalising (three different results is already the dearest), `releaseGIRegistrationSlots`, `resolveDispute`, `settleRecomputation`, `expireDispute`. A blacklisted person can't make punishing dearer: a jail-level miss by them reverts the whole call, which is already documented (`Documentation/technical/contracts/DinValidatorStake.md` §14 No. 2).

## HELD
Nothing new found. The blacklist revert above can stop a round, but it is already documented. I did not do a separate security review beyond the code these calls touch.
