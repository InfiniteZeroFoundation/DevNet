**Baseline:** 15 tests pass. **20 bugs: 6 caught, 14 survived** (9 a, 5 u, 0 b, 0 c).

TC/TA = task coordinator/auditor, VS = stake, EM = emission, DC = coordinator, FR = router, MR = registry.

| Id | In | Change | Result |
|---|---|---|---|
| Z1 | TC | `releaseGIRegistrationSlots`: `_GI < GI` → `!=` | SURVIVED a, R8 |
| Z2 | TC | `setGenesisModelIpfsHash`: no phase guard | SURVIVED a, R10 |
| Z3 | TC | `setTier2Score`: no phase guard | SURVIVED a, R10 |
| Z4 | TC | `settleRecomputation`: bond `+=` → `=` | SURVIVED a, R1 |
| Z5 | TC | recount pool from `GI`, not `_GI` | CAUGHT "R9: the recount group doesn't follow the draw" |
| Z6 | TC | `commitT2Aggregation`: no active-stake check | CAUGHT "R10: someone without live stake combined" |
| Z7 | TA | `revealAuditScore`: no `onlyCurrentGI` | SURVIVED a, R7/R10 |
| Z8 | TA | `registerDINAuditor`: no `onlyCurrentGI` | SURVIVED a, R10 |
| Z9 | TA | `slashAuditors`: `else if` → `if` | SURVIVED a, R4 |
| Z10 | TA | data-dispute penalty also after settlement | CAUGHT "R1: INZ appeared or vanished", "R7: earned pay could not be taken out" |
| Z11 | TA | `validateGIStart` checks typed-in `modelId`, not registered id | SURVIVED a, R10 |
| Z12 | VS | global misses `>=` → `>` | CAUGHT "R4: penalties … wrong" |
| Z13 | VS | lifting a ban also ends a running jail | SURVIVED a, R2 |
| Z14 | VS | global miss trimming off by one | CAUGHT "R4: penalties … wrong" |
| Z15 | EM | schedule keyed by caller, not model | CAUGHT "R1: INZ appeared or vanished" |
| Z16 | DC | `mintEmission`: no mint cap | SURVIVED u |
| Z17 | DC | `depositAndMint` works after faucet retired | SURVIVED u |
| Z18 | FR | `removeFeeSource` doesn't remove | SURVIVED u |
| Z19 | MR | `approveModel`: rejected request can be approved | SURVIVED u |
| Z20 | MR | stopped model may request new papers | SURVIVED u |

**Holes, worst first, with the smallest check.** Written as tests in `work/Probe.t.sol`: all 14 pass on the real contracts and fail with the 14 survivors planted together.

1. Z7: sealed in round 1, opened after settlement, still paid. `SystemHandler._tryForbidden`: with a past round's seal, `revealAuditScore(gi-1, …)` must fail. (My test mocks the round number and phase.)
2. Z2: the owner can reset a running round. Add to `_phaseOutOfOrder`: genesis hash refused after setup.
3. Z4: two won challenges, one bond lost. `RareCases`: same challenger wins two batches before claiming; balance must be restored.
4. Z8: `_joinAtTheWrongTime`: during auditor sign-up, `registerDINAuditor(gi+1)` must fail.
5. Z11: `RareCases`: model deployed with a wrong id, then stopped; `startGI` must fail.
6. Z1: `_release`: also try `gi+1`; expect `TC_GINotEnded`.
7. Z9: `RareCases`, strict model: one far score plus one missing; loss must be exactly 3 INZ.
8. Z13: `test_aBanFreezesTheStake`: jail, ban, unban; still inactive.
9. Z3: `_phaseOutOfOrder`: `setTier2Score` refused outside its phases.

Pattern: wrong-round guards go mostly untested.

Neither claimed nor listed (u), all for `RareCases`: Z16 `fundGI` above the cap fails; Z17 buying after `retireFaucet` fails; Z18 removed source can't route; Z19 approve after reject fails; Z20 `requestManifestUpdate` on a stopped model fails.

**Lucky catches:** none. All six also fail `test_mostRoundsReachTheEnd` (fixed moves). Z15's message says R1; the fault is R12.

[removed: findings held for Abraham, see the hard limits in PROMPT.md]
