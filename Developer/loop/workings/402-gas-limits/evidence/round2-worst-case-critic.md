**Verdict:** the numbers hold up. Every figure in the tables reproduces, and I couldn't beat any row by 2%. Several sentences around the numbers are false or misleading. The worst is the claim that the round stops for good at 125 updates: auditors unstaking un-sticks it.

The full suite ran: 26 passed, 1 skipped, 3m04s. I also re-ran small 10,000 (34.16) and N=1000 for PLAY 1-5; all match the page. I did not re-run the slash rows at 2,000 and 10,000, and I did not check the external links (no network).

My scratch tests are out of the tree and saved at `/tmp/claude-0/-home-claude/6778e85f-ca4a-5cdb-b99b-58cf23b68ec7/scratchpad/CriticScratch.t.sol.txt`. Copy it to `foundry/test/CriticScratch.t.sol` to run it. The worktree is clean and nothing in `src` changed.

## MUST FIX (false or misleading)

**1. "The round stops there" and "On the real network, a round can't reach the calls after the first one that doesn't fit" are false for the draw.**
- `createAuditorsBatches` caps the batch count by *currently active* auditors (`DINTaskAuditor.sol`, step 3). When auditors unstake, the same call shrinks and can be retried.
- `test_d_unstick190` uses 300/300 and 500 updates:
  - With everyone present, the call fails under the cap.
  - After 190 auditors call `unstake`, the draw needs 15.61M. It succeeds under the cap with 36 batches.
  - Later calls also fit: close 7.29, autoCreate 13.74, T1 6.00, slashAuditors 1.66 (nobody missed).
  - The round ends **with a model**.
- 180 leavers is not enough (17.02M).
- `autoCreateTier1AndTier2` has the same active-count cap. I read that in the code and did not test it as a rescue.
- "No way to end a stopped round yet (#222)" may be literally true, since there is no abort. Next to "stops there" it reads as permanent.
- Suggested wording: "stops unless roughly 185 or more of the 300 auditors unstake, which nobody can force".

**2. The penalty stop also has an undisclosed way out.**
- `test_c_unstickSlash` uses 500 updates with everyone missing their last score. `slashAuditors` needs 41.66M (nobody had asked to leave).
- If the representative calls `setMinStake(1)`, `s1Amount` rounds to 0, the penalties are skipped, and the call needs **5.32M**. It fits, but at the cost of no penalties, and the minimum stake is network-wide while it is changed.
- `setS5GlobalParams(0,0)` only gets it to 27.91M.
- The page discusses rescue only through Ethereum-originated transactions ("Nobody has tried whether a stopped round could be rescued that way"). It should mention these two, without necessarily recommending them.

**3. The headline "In the worst case we found, that starts at 86 updates" needs a non-default switch, and the headline doesn't say so.**
- 86 is the `setS3SlashingEnabled` case, which is off by default. The default worst case starts at **92**.
- It also contradicts "They hold for the default settings" under Limits.
- "If many auditors miss a score" understates the assumption. In the test *every* seated auditor misses, and for 86 and 92 every one also has the jail history.
- "With 300 auditors, at most 85" in the options table has the same problem.

**4. The 60/63/1,000 example: "the round ends with a model" holds only if all 63 aggregators register and stay active.**
- Gas is fine in all three plays run: EveryoneAnswers max 9.00, AuditorsWorstCheckOn 11.69, AggregatorsWorst 4.76. First-time plays weren't run at this size, but they are cheaper than worst.
- The draw needs 20×3 + 3 = 63 *active* aggregators. In `test_c_oneAggregatorLeaves`, one of the 63 unstakes before the draw. The result is 20 T1 batches, **no final batch and no model**.
- By the same arithmetic, 62 sign-ups also give no final batch. 63 is a cap with zero slack, yet the page offers it as a working example. Say so, or use a higher aggregator cap and re-measure.
- The test asserts a model only in the EveryoneAnswers play.

**5. "Those 100 batches also use up all 300 aggregators, so nobody is left for the final batch and the round ends without a model" is false as a general statement.**
- The 100 batches in the previous sentence are audit batches. T1 batches come from *accepted* updates.
- It is true only when 299 or 300 updates are accepted.
- Counter-example in `test_c_unstickSlash`: 500 updates, 300/300, 200 accepted. That gives 67 T1 batches and a finalized model.
- Add "if all, or all but one, of the 300 are accepted".

**6. "Measured with the sizes the contract's comments give" is half false.**
- The comments give ~125 bytes for the sealed address (`DINTaskAuditor.sol:1044`).
- I found no 92-byte key size anywhere in `DINTaskAuditor.sol` or `DINShared.sol`. The test's `_testData` comment ("Sizes as the contract describes them … 92-byte sealed key") makes the same claim. Cite where 92 comes from.

## Attempts to beat the numbers (none succeeded)

| Row | What I tried | Result |
|---|---|---|
| `slashPartial` history, one person | 1,500 random histories at default settings: 4 models, rounds advancing, time passing, jail and reactivation, withdrawals, per-model and global trimming | Best 233,601; the page's history needs **233,960** |
| `createAuditorsBatches`, 100 | 6 different sets of 201 leavers | 14.156–14.164M (+0.06%) |
| `autoCreateTier1AndTier2`, 100 | 198 aggregators leave | 11.75M, below the page's 11.78M |

- By reading only, I found no dearer variant for `closeLMsubmissionsEvaluation`, `finalizeT1Aggregation`, `slashAggregators` or the dispute calls. At most two aggregators per batch can be at fault, because finalizing needs two submissions.
- "About a quarter more than its receipt shows" is true. `slashAuditors` worst needs 55.19M against a receipt of 43.46M (+27%), and 18.28M against 14.40M. `slashAggregators` worst is +25%.
- The harness counts calldata correctly. 1,000 non-zero bytes to an empty account gives 37,000.

**Missing calls:** I read every loop in the ten contracts I grepped plus `DinValidatorStake`. No state-changing looping call is missing. `emissionAtEpoch` and the getters are view-only.

## What the test does and doesn't assert

**Good:**
- It asserts batch count, number punished, and number newly jailed (epoch == 2), and it checks the exact burn for disputes.

**Gaps (minor, but this is what you asked):**
- `_checkPunished` only checks that stake *dropped*. It doesn't check the amount (3, or 10 when escalated) or that both pots were hit, which is the page's stated assumption ("a penalty comes out of two pots").
- First-time plays don't assert that nobody was jailed.
- `test_largest_drawingAuditBatches` asserts no batch count (41/42 and 40/41) and doesn't confirm who left.
- `_closeLimit` doesn't assert that every update was voted down in the refuse case. It takes the max of two cases, and doesn't say which one won.
- `resolveDispute`'s "only three left, last in the draw" is not asserted. If the copied shuffle drifted from the contract's, the only signal would be the 1% gas check.

## Minor wording

- "only one of the three auditors votes for each update" reads as if the other two are absent. All three score; two vote against.
- No assumption is listed for `autoCreateTier1AndTier2` (everyone present, every scored update accepted) or for `releaseGIRegistrationSlots`.
- "Both work in batches of three people and three updates": the last batch can hold two updates, and the final batch combines T1 results, not updates.
- Limits names only `setS5GlobalParams`. `setS5RecidivismParams` also lengthens a memory, and `setMinStake` / `setS1SlashFractionBps` also change penalties.
- The options table omits the no-code option: the model owner controls when registration and submissions close, so they can close early. It's racy, but available today.
- "It fails if one is … fits where it didn't before": it also fails the other way round.

## HELD (possible new way to stop the network)

**One blacklisted auditor can make `slashAuditors` revert for the whole round, at any size.**
- `_jailInternal` reverts with `ValidatorIsBlacklisted` if the person is blacklisted, and `slashPartial` calls it when a miss escalates. Nothing catches the revert.
- Tested in `test_d_blacklistedStops` with 60 auditors and 60 updates. One auditor had 5 recent misses elsewhere, missed a score here, and was blacklisted before penalties. `slashAuditors` reverted with `0x38d73b75` = `ValidatorIsBlacklisted()`. After `unblacklistValidator` it worked.
- The trigger is the representative's own action (`onlyOwner`), and it is reversible. An outsider can't cause it alone, but blacklisting a repeat offender mid-round is exactly when it would happen.
- By reading, `slashAggregators` has the same path, untested. A keyword search of `Developer/issues`, `design`, `tasks` and `Documentation/technical` turned up no mention, but I haven't checked GitHub.

I found no new way to steal.
