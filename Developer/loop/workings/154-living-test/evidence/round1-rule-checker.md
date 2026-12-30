RULE CHECK: RULES.md vs test, contracts, design, paper, issues (commit 9a8225a)

Nothing in the repo was changed, and nothing was posted. I ran everything in my own copy at .../scratchpad/checker, with extra counters added. "Baseline" means unmodified contracts in the 60-game test. "Planted" means I broke a contract in the copy and reran the 60 games plus 32 invariant runs of 150 moves. For planted runs I started the chain at block 1000 instead of 1, because at block 1 my bad seed block came out as 0 and tripped an unrelated error.

File names: RULES = Developer/loop/system/RULES.md. Round, Handler, Players, Base = foundry/test/system/System*.sol. KB = KnownBroken.t.sol. LT = LivingTest.t.sol. TC, TA = the two task contracts. MD = MECHANISM_DESIGN.md.

KnownBroken result: all 13 tests fail, and each fails for its own stated reason, not a setup mistake. The traces show TC_InsufficientSubmissions (#222, twice), TC_NotEnoughApprovedModels and TC_FailedToFinalizeEvaluation (#440), and an out-of-bounds read of a missing final batch (#431).

=== A. SERIOUS: a new bug can pass, or a "holds" is not true ===

1. R5/#431: a missing final batch is excused whatever caused it.
- Round:634-643 reads hasT2 from the contract. It insists on a final batch only when every aggregator who joined is still active. Otherwise it notes "too few aggregators (#431)".
- Baseline: in 50 draws (34 of 60 games) a final batch was due by the contract's own formula, and the test would not have noticed its absence.
- Planted: "drop the final batch if anyone is inactive". The invariant test PASSED. No rule fired in the 60 games. Only the finish-rate limit tripped (414 of 728 against a 60% floor), and the message named no rule.
- Fix: compute it exactly. maxT1=min(need, joined/3); due = joined-3*maxT1>=3 && working>=3*(n+1); assertEq(hasT2, due).

2. R9: "The draw can't be fixed before its block exists" is skipped in exactly the bad case.
- Round:270-271 reads the seed block from the contract and tries the early lock only if that block is still ahead. If the contract picks a block already mined, the check is silently skipped.
- Planted: both seeds set to the previous block. BOTH tests PASSED.
- For challenges the early lock is never tried at all (Handler:349 rolls past it).
- Fix: record the block when the phase closes and assert seedBlock == that block + 7. Add an early-lock attempt for challenges.

3. R12: "stops at the end" is never reached.
- Baseline: 335 issuances, only 13 in the second period, 0 in the third, 0 "issuance finished". That note is not in LT's must-happen list (LT:48-80 of that file).
- Planted: removed the EmissionExhausted check. BOTH tests PASSED.
- "Current and next round" (RULES, R12 limits) is also wrong. Only the next round is ever funded (Handler:100, Round:129).
- Issuance for a stopped model is skipped, not tested as refused (Handler:102).
- Fix: add a directed test that funds 9 rounds plus one, or shorten the schedule. Add "issuance finished" to the must-happen list. Say "next round only".

4. R9/#432: dropped updates are neither checked nor counted, so a new cause would go unseen.
- Round:345 and 619 accept any batch of 2 or 3. Nothing compares the total with what was due.
- Planted: every T1 batch takes only 2 updates, so 6 accepted gives 4 combined. BOTH tests PASSED.
- Baseline: accepted updates were left out in 121 rounds: 84 leftover-of-one, 37 too few aggregators.
- In 373 of 701 rounds a sent update was never scored at all. #432 covers only accepted updates, and I found no issue for this audit-side drop. RULES says nothing about it.
- Fix: assert the total equals min(count, 3n), minus a leftover of one. Say in R9's limits that updates can go unscored.

The planted changes in 2, 3 and 4 were in one build. That build passed the full 60-game test and all 32 invariant runs.

5. R3 is marked "holds" but is broken inside its own stated limit.
- RULES R3 says it holds if at least two of three in a batch are honest and answer, and "outside that limit it is broken, below".
- #181: test_181 has all three original aggregators honest and answering, and the recount group still pays.
- #441: test_441 has the other two auditors honest and answering, and the third still pays.
- Fix: list #181 and #441 as exceptions in R3's row, not as "outside the limit".

6. R3's own assertions cannot fail.
- Handler:413 sits inside `if (wrong)`, where wrong is already accepted != truth. It repeats the condition above it.
- Round:907: with two truthful answers, Round:830 (labelled R6) has already failed first.
- Round:865: uses only the test's own books. With an honest majority the score is always within a few points, never 40 away.
- The real check is the stake comparison labelled R4. Planted: "always punish the first T1 seat". It was caught, but as "R4: penalties for aggregators are wrong". So LT's claim that each message carries the rule it checks is false for R3.
- Fix: before each settlement, list honest people who did their job and assert afterwards that their stake is unchanged, with an R3 message.

7. R3: honest people fined for a missed duty are not checked or noted.
- Round:852-856 and 902-903 fine anyone without an answer, whatever their behavior type. The comment says it "was a choice, or the price of an earlier one".
- Baseline: 13 honest-type validators were fined this way. 9 were leaving. 4 had fallen below the minimum stake, and 2 of those 4 had an earlier loss the test itself calls unfair (#181, or #433/#194). So one unfair penalty causes a second, uncounted one.
- Asking to withdraw even a small part mid-round also stops a person from working. RULES says people may leave freely, but not that it costs them.
- Fix: note honest misses by cause, fail on any other cause, and add it to the limits.

[one finding removed: see hard limits in PROMPT.md]

9. R4 is marked "holds" against sources it contradicts.
- Paper 8.1 and MD section 4 both say a proven false result costs the entire stake plus removal. The code takes the minimum stake (TC:1708), and the test's books copy the code (Handler:414).
- RULES lists this as question 3, but #439 opens with "Decision: Abraham has confirmed that the design stands".
- Fix: move #439 to Broken under R4 with a test that uses a validator staking more than the minimum.

=== B. Known-reason exits filed under the wrong number ===

10. "stuck: too few auditors/aggregators (#222)" (Round:314, 325, 593, 607).
- #222 describes batches that don't reveal, not too few people signing up or staying active. The abort in PR #337 would rescue it, but the issue doesn't name it.
- It is a quarter of all stuck rounds (50 of 203) and is missing from the Broken table.
- Fix: give it its own row, and comment on or open an issue.

11. "stuck: too few updates (#440)" for zero updates (Round:316-321).
- Any refusal at all is accepted. The actual cause is an arithmetic underflow (panic 0x11) in createAuditorsBatches, which #440 never mentions. RULES says "one or two updates". 24 cases in the baseline.
- Fix: check for that exact panic, and add "none" to the row and the issue.

12. "recount impossible: nobody left to draw (#181)" (Handler:366-371).
- #181 doesn't describe this. I reproduced it: 5 aggregators, 3 updates, two cheats. The challenge is right, but resolveDispute(upheld) always reverts with TC_NotEnoughValidators and expireDispute is refused. The challenger can only lose the 100 INZ bond or leave it locked.
- windDown (Handler:776-778) tries 5 times and then moves on without checking the challenge closed. The refusal itself occurred 3 times in the baseline. None of those had a rightful challenger.
- Fix: a new row or issue, and assert in windDown that every challenge closes or is counted.

13. "#433, #194" is one label for several cases (Round:906-908).
- It joins one-cheat-one-missing (#433), two agreeing cheats (#194), and three different answers settled by seat order.
- Fix: split the notes by vote pattern and fail on any unlisted pattern.

14. R5 lists #431 as a reason a round "stops". It doesn't stop. It finishes, pays out, and has no model.
- Fix: say "or finishes without a model (#431)".

=== C. KnownBroken tests that won't notice a fix ===

15. They test one function, not the rule. KB says a test starts passing when its issue is fixed.
- #222: the agreed direction is a permissionless abort (Abraham's decision; abortGI in PR #337). test_222 (x2) only retries finalizeT1/T2, and the owner-gone test only tries releaseGIRegistrationSlots. All three would still fail after the fix.
- #431: the issue suggests reverting if the final batch can't be filled. test_431 would then fail in a setup step.
- #440: closing the round another way would still fail both tests.
- Fix: a helper that asks "can anyone get this round to a finished or aborted state?", or a note in each test that it must be rewritten with the fix.

16. Nothing runs KnownBroken automatically. gates.sh excludes it, so nobody hears when one starts passing.
- .github/workflows/ci.yml:86 runs plain `forge test`, so a PR to develop containing this folder goes red on 13 tests.
- Fix: a gate that expects exactly these 13 failures, plus an exclusion or inversion in CI.

17. "In the fewest steps" isn't true for #431. Three updates and three aggregators are enough (I ran it). The test uses six and eight.
- #194 and #181 use nine aggregators; by reading, six should do.

18. Rows that tell only part of the issue:
- #194: the false result also stays in the model. Neither RULES nor the test says so.
- #441: the owner's 25% penalty comes out of the validators' pay pot. Missing, though the paper says the owner is penalized. Also, the test wins by the owner's silence, not by showing the data is unusable. In the living test a challenging auditor always goes on to score, so this loss is never played there.
- #432: uneven weighting is missing, though paper step 8 says equal weight.

=== D. "Limits" that aren't honest or complete ===

19. R7: "Everyone can collect exactly their share."
- Pay in a stuck round is locked forever, and the limits don't say so.
- Earlier FINISHED rounds of a model that later got stuck are skipped by the final payout check (Handler:774): 287 of 498 finished rounds.
- The leftover check (Handler:809-814) uses only the test's own numbers. The real check is the balance in R1.
- Fix: run _payEveryone for ended rounds of stuck models too, and add the limit.

20. R8: "holds a place only in rounds that aren't closed yet" is false as written.
- Places stay taken after a round ends until the owner alone calls release (TC:1344). The books copy that behavior (Round:955-970).
- MD section 3 only talks about a cap, not giving places back.
- Fix: "until the owner releases them after the end", with the limit "an owner who never does keeps them taken".

21. R1: "for every contract separately" is false for ETH. LT/Handler:742-743 adds the shop and the registry together, and the router and the treasury together.
- Players:11-13 says the books are "never read back from the contracts", but the exchange rate, registration fee, stake floor, draws and hasT2 are.
- An unmentioned owner power: setDinToken can be changed at any time (TA:458), which would strand pay and bonds.
- Fix: check each balance separately, and soften both sentences.

22. R9: "Jobs are separate" doesn't mention #410. An auditor can also send an update and score it. No validator ever sends one in the test.

23. R11: "a data holder had to stake" (Round:252) can't fail. Those addresses never stake. The real check is the next line, where the update is accepted. Assert a zero INZ balance on the first update instead.

24. R6: the middle score is compared with the contract only for accepted updates (Round:522-527). The "minority moved a score" check (Round:577) uses only the test's own numbers.

25. Smaller R2 and R4 gaps:
- R2 doesn't say that only one withdrawal can be pending, or that leaving while in jail isn't tried.
- R2's "exactly what people put in" should add "minus penalties".
- R4 doesn't say that S6 on the design's list is never applied by any task contract.

26. "Two models at a time" and "at random after every move":
- After 5 models no more are added (Round:103). 24 of 60 games ran out of models, and 921 of 9,000 moves did nothing.
- checkRules covers only R1, R2, R8 and R12. The rest are checked when their step happens. The 60-game test runs checkRules every 25 moves.
- The finish-rate floor is 60%. The baseline is 62%, so it is close to failing by chance and weak as a signal.

=== E. References and questions ===

27. Wrong paper rule numbers. In section 5.1, staking is rule 1(c), rule 2 is storage and hardware, and subgroups are rule 3.
- R2 should cite rule 1. R9 should cite rules 1 and 3.
- The seven-day wait is in MD section 3, not paper 8.1. "Stopped models can't start" (R10) is paper 8.2.

28. Question 4 says "The living test counts how often this happens". It is counted (10 times in the baseline) but never printed and isn't in LT's list. Add it to the list. The rest of question 4 is true, except that even when a penalty is taken, it comes from the pay pot (see 18).

29. Questions 1 to 3 are true but aren't open. #340, #283 and #439 each record a decision. Rename the section, or split it into "decided, not built" and "open". Only question 4 is a real question.

30. Differences missing from that section:
- Paper 8.1 has time-based, network-wide issuance; the code pays per round (#425). R12 cites only the design doc.
- Paper rule 5(c) has a final round; the code has none (#443).

31. "Mapped" rows are broadly true. Two notes:
- "Can't be tested here yet" is wrong for the representative's row. Banning, stopping and upgrading can all be tested in Foundry.
- The #464 link is an open question about storage, not a test that takes files away.

32. Base:23 says "two things differ" from the deploy script. Order and values do match. Starting settings changed later (place cap and stake floor in some games; launch split and deviation penalty on every second model) are in Players and should be mentioned there or in RULES.

=== Rule by rule ===
R1: real check (Handler:728-743, 758). Can fail. ETH is lumped together (21).
R2: real check (Handler:752, 756, 792). Can fail. Reference wrong (27).
R3: real only through _checkStakes (R4). Its own assertions can't fail. Limit is wrong (5-8).
R4: real check (Round:927). Can fail. Copies code against the design on #439 (9).
R5: real check (_must calls, Handler:773). Loose exits (1, 10, 11, 14).
R6: real check (Round:521-526, 829-830). Can fail. Partly on its own numbers (24).
R7: real check (Handler:226, 241). Skips stuck models (19).
R8: real check (Handler:754). Rule wording is false (20).
R9: seats and double-counting real. The draw check and dropped updates are not (2, 4).
R10: real. All 16 moves exist, though some do nothing in some states. Limit is honest.
R11: real through the accepted call. One empty assertion (23).
R12: amounts, once-only and strangers are real. The end is never reached (3).