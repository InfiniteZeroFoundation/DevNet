Read-only review; nothing was built or run. Every "would stay red / go green" below comes from reading code. KB = KnownBroken.t.sol, SR = SystemRound.sol, SH = SystemHandler.sol.

**OPEN MISMATCHES**

1. **SystemPowers.sol:13 and RULES R10: "every restricted function of all nine contracts".** False. Missing:
   - `transferOwnership` and `renounceOwnership`, inherited by all nine (18 functions). These are the strongest powers.
   - `DINModelRegistry.requestManifestUpdate` (`onlyModelOwner`, refusal `NotModelOwner`).
   Every other gated function is listed. `DinFairLaunchDistributor` is a tenth contract (deposit, setRoot, openClaims, sweepUnclaimed) and is outside the claim.
   Fix: add the missing ones and name the excluded contract.

2. **R10 "everyone waits their turn": `holds`.** Early opening is tried only for T1 (SH:745-753). `TA_RevealPhaseNotOpen` and `TC_T2RevealPhaseNotOpen` appear nowhere in the suite. Removing the phase check from score or T2 reveals would go unnoticed. Of the owner's phase calls, only a skipped `startGI`, an early `endGI` and an early release are tried out of order.
   Fix: try both early reveals and one wrong-phase owner call per step, or narrow the cell.

3. **R9 "each draw comes from the block announced for it".** Only the stored seed is checked (SR:314, SH:379). Nothing links seats or the recount group to it, so a contract that ignored the seed and seated people in sign-up order would pass. The disclaimer "how random the draw is" doesn't say this.
   Fix: recompute the shuffle, or say "the seed comes from…; that seats follow it isn't tested".

4. **R5 "if a round stops for any other reason, the test fails".** False. SR:677 and SR:691 excuse "too few aggregators". That is in neither the Broken table nor LivingTest's counted list. The two "too few auditors" exits (SR:343, 354) also carry no issue number.
   - SR:354 and SR:691 give up after 12 tries although people can return. The state is retryable, so "can never move again" (SystemPlayers:40) is false there.
   Fix: list the reason and correct the comment.

5. **A real problem is hidden by a note.** If fewer than three spare aggregators exist, `resolveDispute(true)` always reverts. A correct challenger's bond then stays locked, or is forfeited if the owner rejects. The test notes this (SH:397), and `windDown` accepts an unfinished challenge if one recount was ever refused (SH:827). It is in no Broken row, and I found no issue for it. R1 says every bond is returned or forfeited.
   Fix: add a Broken row and test. Excuse it only if spares are still below three at the end.

6. **KB:217 "they ask for an outcome and not for a particular fix".** False for several tests:
   - **#433** (KB:311): the issue's own fix, treating a batch without two matching results as failed, may make finalize revert. `_owner` requires success, so the test stays red.
   - **#181, #194, #439**: #181's approved Stage 1 moves rulings from the model owner to the representative. All three prank `owner`, so they revert. In Stage 2, silent recount members are rightly penalized. The #181 test never answers, so it stays red.
   - **#441** (KB:363): the dispute opens after scoring starts. If the fix blocks phase changes during a dispute, `_owner` reverts and the test stays red.
   - **#440, zero and one update**: `_tryToEnd` (KB:164) claims "every step in order" but omits `lockAggSeed`. The zero-update path also lacks `startLMsubmissionsEvaluationReveal`. A fix that lets the owner walk through normally stays red.
   Fix: accept a revert as a valid outcome, use whoever may rule, and complete the step list.

7. **Tests that turn green without the fix:**
   - **#440**: `abortGI` alone turns all three green, but #440 says an ordinary quiet round shouldn't need an abort.
   - **#431** (KB:295): any revert of the draw passes, although the round is then frozen. That moves the problem to #222.
   Fix: for #440, assert a normal close. For #431, also assert that the round can end.

8. **Issue attributions that don't fit:**
   - **#222** never mentions too few auditors at sign-up. The missing owner is only implied, in the decision comment.
   - **#440** covers one or two approved updates, or none scored. It doesn't mention zero submissions, which is a different failure (an arithmetic panic in `createAuditorsBatches`).
   - **R8**: an owner who never releases places after a *finished* round isn't #222, and an abort wouldn't help.
   - **"round was over first (#441)"** (SH:585): #441 doesn't mention settlement. The counter also includes false answers, so it doesn't count only silent owners, as difference 8 says.
   Fix: extend the issues or change the references.

**Rule by rule**
- R1, R2, R7, R8, R11, R12: the main checks can fail and compare contracts with independent books. R1 has the bond gap in item 5.
- R3, R4: can fail; wording problems below.
- R5, R9, R10: can fail, but overclaim (items 2-4).
- R6: can fail through the approved list, the approved medians and the accepted result. One assertion is empty (below).

**Broken rows not named above** (#432, #434, #238, NEWISSUE): each describes its problem correctly and the test fails for the right reason. An event-only fix for #432 or NEWISSUE stays red, although the rows complain that "nobody is told".

**MINOR**

- **SR:661 "a minority moved a score" can't fail.** It compares the test's own median with the test's own truth. The contract is checked only at SR:604, and only for approved updates. Fix: compare `finalMedianScore` for every evaluated update.
- **SR:974 "it must be one of these".** The last branch (SR:979) accepts anything. Contract refusals are caught elsewhere, but a player the test forgot would be hidden. Fix: record each blocked attempt and assert it.
- **SR:1050 label.** Three different results are labelled #194 ("two false results"). With no two agreeing, that is #433. The label hides no new bug, because `_accept` checks the winner.
- **SR:347** accepts any panic code, not only underflow. Fix: compare the full revert data.
- **R4 "by the amount in today's code… except #439".** Contradictory: #439 *is* today's amount. Fix: say "by the decided amount".
- **R3 lists #441 and #181 as exceptions**, but those people gave no answer, so the rule as worded doesn't cover them. The random game never plays #441's case, because honest challengers still score.
- **#194 test (KB:339):** the stake assertion fails first, so the "still in the model" half isn't shown today.
- **#441 test:** the challenge is upheld by the owner's silence, not "proven right" (KB:362).
- **Test-data bonds:** no second ruling is ever tried, and `windDown` never closes open ones.
- **#222 row, "a batch":** true for combining batches. An audit batch missing two people doesn't stop the round if another batch is scored.
- **"Every failure message starts with the number of its rule"** (also LivingTest:13): false at LivingTest:113-116 and 160, and in HandPlayed.
- **KB:209 "each already on GitHub":** false for `test_new_…`.
- **SR:493 "the copycat waits for the neighbor's answer":** it doesn't; it may seal first.
- **SH:846 "less than one unit for each person":** the bound is three.
- **CI:** `ci.yml:86` runs plain `forge test`, so merging these files makes CI red. Only `gates.sh` skips KnownBroken.
- **NEWISSUE** still needs its number.