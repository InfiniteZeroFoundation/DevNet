DON'T BLOCK. Nothing pushes hard against the paper, and most gaps are admitted. Fix 1-3 before merging. I read the files and ran nothing. I checked one contract, DINTaskAuditor.sol, to confirm finding 2.

**Findings, most serious first (all minor)**

1. **R3's `holds` is too strong.** The rule: "Someone who did their job truthfully keeps their stake, when at least two of the three people in the batch are honest and answer". Recount people are drawn from the round's other aggregators. One who worked truthfully in an honest batch still loses the minimum stake. The random game books this as "known unfair penalty: recount group had no way to answer (#181)". The cell mentions #181, but the label contradicts it, and four R3 cases sit under Broken.
Fix: "`holds, except` #181, #441; outside the limit: #433, #194".

2. **A cost to blameless people is missing (point 4).** Difference 8 covers only the case where "nothing is taken". When something is taken, it is 25% of the round's pot (`_dataDisputeMoves`; `giRewardPool[gi] -= penalty`). That pot pays validators and, by default, data holders. The owner has already paid it in, so honest people earn less for the owner's fault. The paper penalizes the Model Owner (5.1 rule 4b). The owner can also set this penalty to zero (`setDisputePenaltyBps`).
Fix: say both in difference 8, and add to the questions: "Should honest people's pay shrink when the owner loses a challenge?"

3. **A comment leans toward more power for the representative (point 5).** KnownBroken `_rule`: "the model owner today, perhaps the representative later (#181)", and the helper accepts that ruling. In the paper the Model Owner rules (5.1 rule 4a), and the open alternative is "fresh, randomly drawn Validators" (9.1).
Fix: replace the comment with that alternative and drop the `rep` fallback.

4. **Difference 6 tells half the paper.** It cites 8.1's recomputation, but 5.1 rule 4a and section 6 also have the Model Owner settle these disputes.
Fix: add that, and that 9.1 leaves it unsettled.

5. **The whole-stake penalty lacks its condition.** Difference 4 and #439 omit 8.1's "not merely rounded differently (§9.1)". Built as written, honest rounding could cost everything.
Fix: add those words to both, and to the #439 test comment.

6. **Open updates belong under the differences.** "Updates encrypted by default" is a core claim (3.2.4). The page admits "Today they are open (#393)" only under Mapped.
Fix: add a line to the differences.

7. **#433 and #194 sit among tests "EXPECTED TO FAIL until its issue is fixed".** #433 follows the paper's own tie rule. Both say "needs a decision first", which is enough for now.
Fix: exempt them in the contract header.

**Seven points**

1. Raw data: pass. Rightly "mapped", not claimed.
2. Open to all, no stake for data holders: pass. R11 is tested, and gas is admitted.
3. Separate checking: pass. R9 admits its limits on randomness and self-scoring.
4. Sealed answers: pass. No new penalties. Question 1 covers missed duties; finding 2 is the gap.
5. Powers: no contract changed. See finding 3.
6. INZ and stablecoin: pass. Difference 2 says data holders' pay is "never in INZ" in the paper and 60% of the pot in code. R7 tests today's code, not the design.
7. True claims: pass. "It's no guarantee of privacy" and "nothing is really trained" are honest. I found no security or income promise.

**References:** the section, rule, step and table numbers I checked are right; only difference 6 is incomplete.

**Other `holds` labels:** R2, R7, R10 and R11 match their tests within the stated limits.

**Known-broken tests:** apart from findings 3, 5 and 7, none pushes toward a fix that breaks the paper. Ending stalled rounds matches 9.2.
