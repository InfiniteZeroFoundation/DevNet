VERDICT
48 single-line bugs were planted, one at a time. 14 were CAUGHT and 34 SURVIVED. Two of the 14 catches are luck: each was caught in 2 of 4 runs.
- The test is good at money totals, stake balances, the median, the majority vote and penalty amounts, for sequences the players actually play.
- It is close to blind to missing permission checks, duplicate or late actions, repeated dispute settlement, randomness, fee splits, and anything its players never try.
- R12's "decays, then stops" and R6's "only updates that pass" are not exercised at all (measured, see EVIDENCE).

HOW IT WAS RUN
- The unmodified code passed before the first bug and again after the last one: 2 passed, 64 runs, 9600 calls.
- Every mutant compiled. I cleared the invariant/fuzz failure cache before each run, so no run replayed another bug's failure.
- "CAUGHT (both)" means invariant_theRulesAlwaysHold and test_mostRoundsReachTheEnd both failed. The second is a fixed-seed replay, so a catch there repeats every time.
- Final `diff -r src pristine_src` is identical. My temporary probe file is deleted. Nothing was committed or pushed.
- I did not run the older unit tests (test/*.t.sol) against the mutants, so some survivors may be caught there. "SURVIVED" is only about LivingTest.

RESULTS

DINTaskCoordinator (5 caught, 9 survived)
| # | Function: before -> after | Result | First failure message |
|---|---|---|---|
| C1 | finalizeT1Aggregation: `votes > maxVotes` -> `>=` | CAUGHT (both) | R6: the accepted result is not the most common one |
| C2 | finalizeT2Aggregation: `totalAggregatorWeight[_GI]++` -> deleted | CAUGHT (both) | R7: the pay is not the share earned: 17396985099042549218 != 8698492549521274609 |
| C3 | commitT1Aggregation: allowed only in T1AggregationStarted -> also in T1AggregationRevealStarted | SURVIVED | |
| C4 | registerDINaggregator: `if (isDINAggregator…) revert TC_AggregatorAlreadyRegistered` -> deleted | SURVIVED | |
| C5 | settleRecomputation: `if (d.finalized) revert` -> deleted | SURVIVED | |
| C6 | lockAuditSeed: `keccak(bh, _GI, "AUD")` -> `keccak(_GI, "AUD")` (blockhash forgotten) | SURVIVED | |
| C7 | resolveDispute: `external onlyOwner` -> `external` | SURVIVED | |
| C8 | registerDINaggregator: registration-phase check -> deleted | SURVIVED | |
| C9 | openDispute, T2 branch: `tier2FinalizedAt` -> `tier1FinalizedAt` | CAUGHT (both) | R5: a fair challenge was refused - refused with 0xa4872ddd |
| C10 | settleRecomputation: `if (submittedCID != disputedCID) continue` -> deleted | CAUGHT (both) | R4: penalties after a challenge are wrong: 0 != 4000000000000000000 |
| C11 | startT2AggregationReveal: `onlyOwner` -> removed | SURVIVED | |
| C12 | lockAggSeed: `block.number <= seedBlock` check -> deleted | CAUGHT (both) | R9: a draw was fixed before its block existed - but it was allowed |
| C13 | expireDispute: `if (d.finalized) revert` -> deleted | SURVIVED | |
| C14 | resolveDispute: `if (d.resolved) revert` -> deleted | SURVIVED | |

DINTaskAuditor (4 caught, 9 survived)
| # | Function: before -> after | Result | First failure message |
|---|---|---|---|
| A1 | finalizeEvaluation: `approved = eligible && median >= passScore` -> `approved = eligible` | SURVIVED | |
| A2 | commitAuditScore: commit phase only -> also in the reveal phase | SURVIVED | |
| A3 | registerDINAuditor: `TA_AuditorAlreadyRegistered` check -> deleted | SURVIVED | |
| A4 | updatePassScore: `onlyTaskCoordinator` -> removed | SURVIVED | |
| A5 | _storeTestData: key stored under `auditors[i]` -> `auditors[0]` | SURVIVED | |
| A6 | _storeTestData: commitment always overwritten -> written only if empty | SURVIVED | |
| A7 | _medianOf, even count: `(a+b)/2` -> upper value | CAUGHT (both) | R6: the score is not the middle one: 78 != 77 |
| A8 | slashAuditors: `deviation > threshold` -> `>=` | CAUGHT, FLAKY: 2 of 4 runs, random test only | R4: penalties for auditors are wrong: 20000000000000000000 != 30000000000000000000 |
| A9 | resolveTestDataDispute: `block.number > expiresAtBlock` check -> deleted | SURVIVED | |
| A10 | _upholdTestDataDispute: `giRewardPool[gi] -= penalty` -> deleted | CAUGHT (both) | R1: a round's pay pot is wrong: 136263975080915598665 != 102197981310686698999 |
| A11 | _tryFinalizeEligibility: `yesVotes >= quorum` -> `yesVotes*2 >= totalVotes` | CAUGHT (both) | R6: the list of accepted updates is wrong: 5 != 4 |
| A12 | submitLocalModel: `modelCID: _clientModel` -> `bytes32(modelIndex)` | SURVIVED | |
| A13 | revealAuditScore: `if (score > 100) revert` -> deleted | SURVIVED | |

DinValidatorStake (4 caught, 5 survived)
| # | Function: before -> after | Result | First failure message |
|---|---|---|---|
| S1 | unstake: `PendingWithdrawalExists` check -> deleted | SURVIVED | |
| S2 | jailValidator: `onlySlasherContract` -> removed | SURVIVED | |
| S3 | slashPartial: `s5EscalationEpoch++` -> deleted | CAUGHT, FLAKY: 2 of 4 runs, random test only | R4: penalties for auditors are wrong: 89704952387535326190 != 96704952387535326190 |
| S4 | slashPartial: `delete _partialSlashTimes` -> deleted | CAUGHT, by the fixed-seed test only (random test missed it) | R4: penalties for aggregators are wrong: 0 != 5000000000000000000 |
| S5 | _trimAndRecordPartialSlash: `>= window` -> `> window` | CAUGHT (both) | R4: penalties for auditors are wrong: 48484040414668435454 != 55484040414668435454 |
| S6 | _applySlash: `slashable = active + pending` -> `active` only | CAUGHT (both) | R4: penalties for aggregators are wrong: 40129048507949986281 != 37129048507949986281 |
| S7 | decrementActiveRegistration: `onlySlasherContract` -> removed | SURVIVED | |
| S8 | claimUnstaked: blacklist check -> deleted | SURVIVED (RULES.md R2 admits bans aren't played) | |
| S9 | addSlasherContract: `onlyDinCoordinator` -> removed | SURVIVED | |

Shared contracts (1 caught, 11 survived)
| # | Contract.function: before -> after | Result | First failure message |
|---|---|---|---|
| E1 | DinEmission.fundGI: disabled-model check -> deleted | SURVIVED | |
| E2 | DinEmission.fundGI: `if (!exists) revert UnregisteredTaskAuditor` -> deleted | SURVIVED | |
| E3 | DinEmission._advanceEpoch: `currentEmissionPerGI * decay` -> `initialEmissionPerGI * decay` | SURVIVED | |
| D1 | DinCoordinator.addSlasherContract: `onlyOwner` -> removed | SURVIVED | |
| D2 | DinCoordinator.mintEmission: `totalMinted += amount` -> deleted | SURVIVED | |
| F1 | DinFeeRouter.routeFeeETH: treasury and validator-pool bps swapped (5%/95% -> 95%/5%) | SURVIVED | |
| F2 | DinFeeRouter.routeFeeETH: `accruedEth[validatorPool] += validatorPoolAmt` -> `+= msg.value` | SURVIVED | |
| F3 | DinFeeRouter.routeFeeETH: pay `treasury` -> pay `owner()` | CAUGHT (both) | R1: ETH was lost on the way: 31352850000000000 != 33003000000000000 |
| R1 | DINModelRegistry.requestModelRegistration: refund `msg.value - fee` -> 0 | SURVIVED | |
| R2 | DINModelRegistry.disableModel: `onlyOwner` -> removed | SURVIVED | |
| R3 | DINModelRegistry.requestModelRegistration: "caller owns the task auditor" check -> deleted | SURVIVED | |
| T1 | DinTreasury.withdrawETH: `onlyOwner` -> removed | SURVIVED | |

EVIDENCE THAT TWO RULES HOLD FOR NO REASON
I replayed the same 60 fixed games as test_mostRoundsReachTheEnd and read the test's own books.
- R12: no model ever got more than 5 issuances. With 3 rounds per epoch, epoch 3 needs 7 and the end needs 9. "issuance finished" was seen 0 times. The second decay step and the stop are never reached there, and E3 survived the random test too. That note is not in the `what[]` list, so nothing complains.
- R6 pass mark: 3079 updates were judged and 2706 had two or more yes votes. Not one of those 2706 had a median below 61, and the highest possible mark is 60. The pass mark never decides anything, because the players' votes and scores always agree.

WHAT IS MISSING, MOST SERIOUS FIRST
Unless stated, forbidden moves go in SystemHandler._tryForbidden. It has 16 moves; only 2 are owner-only calls on the task coordinator, and none is on test-data or manifest calls.

1. Strangers and permissions (D1, S9, T1, S2, S7, C7, A4, R2, C11). With D1 or S9 anyone can make themselves a slasher and burn all stake. With T1 anyone empties the treasury's ETH. With S2 anyone jails every validator. The test tries `stake.slash`, `incrementActiveRegistration`, `withdrawERC20` and `enableModel`, but not their siblings.
   Add: a table of EVERY restricted function on all nine contracts, called by a random validator, client, outsider and (where not allowed) the model owner, each with its expected error. Hand-picking 16 is the root cause.
2. Emission to an unregistered contract (E2). Anyone can deploy a fake auditor contract and have INZ minted to it.
   Add: a forbidden move calling `emission.fundGI(gi, fakeAuditor)`, expecting UnregisteredTaskAuditor.
3. Second unstake while one is pending (S1). It overwrites the first pending amount, so the user permanently loses that stake. `_moveStake` only ever tries to claim once `leaving[v] > 0`.
   Add: in that branch, if active stake remains, `_mustFail(unstake(1), PendingWithdrawalExists)`.
4. Repeated dispute settlement (C5, C13, C14). The same dispute can credit the bond repeatedly (paid from other people's bonds), slash the same people again, or burn the bond again. `_resultDisputeMoves` stage 3 only tries the bond claim.
   Add: at stage 3, after every close, `_mustFail` for resolveDispute, settleRecomputation (both true and false) and expireDispute.
5. Sealing after others have opened (C3, A2). This defeats commit-reveal: wait, read the neighbour's opened answer, seal the same one, open it. R10 claims this is covered. It is not.
   Add: at the start of the reveal steps in `_scoreAll` and `_combineAll`, let someone who has not sealed (a Missing or Sloppy player) try to commit; expect TA_CommitPhaseNotOpen, TC_T1AggregationNotStarted or TC_T2AggregationNotStarted.
6. Joining twice, joining late (C4, A3, C8). A duplicate can take several seats and flip a vote. `_joinAll` skips anyone already in, so it never tries. R9 claims "nobody sits in two seats", but only output seats are inspected and no one ever attempts it.
   Add: in `_joinAll`, `_mustFail` a second join for an existing member; in `_step`, `_mustFail` a join from every state outside the registration phase, for both roles. Also compare getDINtaskAggregators/getDINtaskAuditors with the test's lists.
7. Predictable draw (C6). Without the blockhash, anyone can compute seats before signing up. RULES.md says randomness isn't tested, but R9 still claims "the draw can't be fixed before its block exists".
   Add: in `_lockSeed`, recompute the expected seed from `blockhash(due)` and compare with auditSeed/aggSeed. Do the same for dispute seeds; `_resultDisputeMoves` also rolls past the seed block without ever trying an early lock.
8. Pass mark never matters (A1).
   Add: in `_submitAll`, give some updates a truth of 35-65, and in `_opinion` let the yes/no vote be independent of the score for some. Count "yes majority but below the mark" in `what[]`.
9. Scores above 100 (A13). One auditor in a two-answer batch can blow up a median and take nearly the whole client pool.
   Add: a persona or probe in `_score` that seals and opens 101 or uint256 max, expecting TA_ScoreOutOfRange.
10. ETH split and accounting (F1, F2). 95% going to the treasury instead of 5% passes, because R1 only checks router + treasury together. Accrued balances larger than the ETH held also pass.
    Add: in `checkRules`, assert treasury ETH == 5% of each sweep (kept in the books), router ETH == 95%, and the sum of accruedEth over all pots == router balance. `routeFeeDIN` is never successfully executed at all.
11. Issuance schedule not reached (E3), and issuance to a stopped model (E1). `housekeeping` deliberately skips disabled models and `_begin` returns early.
    Add: when disabled, `_mustFail(fundGI, ModelDisabledForEmission)`; set EMISSION_EPOCH_LENGTH = 1 or issue in most rounds; add "issuance finished" and "third epoch reached" to `what[]`.
12. Test-data handling (A5, A6, A9). Two of three auditors get no key; replacement data keeps the old commitment; the owner can answer after the deadline.
    Add: after `_handOutTestData` and after reassignment, compare encryptedTestDataKey for each seat and testDataCommitments. Reassignment uses `_commitment(…, 0)`, the same value as the first hand-out, so it cannot see a stale commitment: use a new version number. In `_dataDisputeMoves`, when late, `_mustFail` the owner's resolve before closing.
13. Mint cap accounting (D2). Issuance would bypass the cap.
    Add: in `checkRules`, assert platform.totalMinted() == minted; play with a mint cap in some runs.
14. Registry (R3, R1). R3 lets someone register another person's auditor contract; R1 keeps the change.
    Add: in `_deployModel`, overpay sometimes and check the refund; try to register with someone else's contract.
15. Stored update content (A12). The update's file ID can be wrong, so auditors would score the wrong file. `_submitAll` destructures lmSubmissions and discards modelCID.
    Add: compare it there.
16. Bans (S8): documented as not played. Add blacklist/unblacklist to `housekeeping`.
17. Luck-dependent catches (A8, S3, partly S4). At 64 runs these are coin flips.
    Add: count "score exactly 40 from the middle" and "missed duty at a second contract after a jail" in `what[]`, or write one directed test for each.

WHERE THE TEST'S BOOKKEEPING COPIES THE CONTRACT, SO BOTH COULD SHARE A MISTAKE
SystemPlayers says the books "are never read back from the contracts". That is false.
- READ BACK: `_buy` computes the expected mint from `platform.dinPerEth()`. A wrong starting rate would pass. Hard-code 1,000,000.
- READ BACK: `_lockSeed` takes `due` from `auditSeedBlock` / `aggSeedBlock`. A wrong or shortened seed delay would pass. Record block + 7 when the phase closes.
- READ BACK: registry fees come from `registry.openSourceFee()` and the model floor from `stake.getModelStakeMin(m)`. Wrong starting fees or a wrongly stored floor pass.
- READ BACK: seats, batch contents and `r.hasT2` come from the contract. A missing T2 is only an error when nobody is inactive AND joined >= (need + 1) * 3; otherwise it is written off as #431. Updates assigned to no batch are never flagged (#432).
- SAME FORMULA: batch counts. `_batchesFor` and `min(need, joined/3, working/3)` restate createAuditorsBatches and autoCreateTier1AndTier2.
- SAME FORMULA: `_judge` restates quorum 2, `yes >= 2`, the rounded-down median and `>= passMark`. Its independent check (a minority can't move a score) covers only the median, not the yes/no decision.
- SAME FORMULA: `_accept` uses the same "first seat wins a tie" loop, so it accepts the #433 behaviour as correct. The independent check only fires with two or more honest answers.
- SAME FORMULA: `_earned` and `_settle` are the same expressions with the same rounding as claimReward and settleRewards. The percentages are hard-coded, which is good.
- SAME FORMULA: `_penalizeAuditor` copies the "stop at the first missed vote, so a miss hides a deviation" order. `_missedDuty` restates 3-in-5-rounds, 6-in-7-days and the reset. `_clearJail` restates the side effect that any stake change ends an expired jail. If those policies are wrong, the test agrees with them.
- SAME LAYOUT: `_sealScore`, `_sealResult` and `_commitment` rebuild the contract's hash layouts. A field dropped from only one side breaks the test, but a field missing from both does not. Only wrong sender, wrong score and wrong result are probed. A seal replayed from another round, batch, update or tier is never tried. (Read from the code, not mutated.)
