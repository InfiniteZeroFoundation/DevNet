**49 bugs planted: 25 caught, 24 survived** (11 old ids all caught; 38 new: 14 caught, 24 survived). The clean baseline passes 5 tests, not 4; I corrected `plant.py`. Each bug got one run, except N23 and N25 (three each).

a = RULES.md claims it, b = stated limit, c = unreachable, u = neither claimed nor listed as untested.

| id | contract | change | result |
|---|---|---|---|
|C1|TC|T1 tie `>=`|CAUGHT R6|
|C2|TC|T2 total weight missing|CAUGHT R7|
|C9|TC|T2 challenge uses T1 time|CAUGHT R5|
|C10|TC|slash all seats|CAUGHT R4|
|C12|TC|draw before block|CAUGHT R9|
|A7|TA|even median|CAUGHT R6|
|A10|TA|pot not reduced|CAUGHT R1|
|A11|TA|vote quorum|CAUGHT R6|
|S5|VS|miss window `>`|CAUGHT R4|
|S6|VS|leaving stake unslashable|CAUGHT R4|
|F3|FR|treasury fee to owner|CAUGHT R1|
|N1|TC|audit seed relockable|SURVIVED a|
|N2|TC|challenge seed relockable|SURVIVED a|
|N3|TC|uphold without draw|SURVIVED a|
|N4|TC|place cap `>`|CAUGHT R9|
|N5|TC|finalized time at batch 0|CAUGHT R5|
|N6|TC|inactive people in recount|CAUGHT R9|
|N7|TC|S4 costs 30%|CAUGHT R4|
|N8|TC|release flag on wrong round|CAUGHT R8|
|N9|TC|startT2 state guard gone|SURVIVED b (7 of 24)|
|N10|TC|T2 score stored at GI+1|SURVIVED u|
|N11|TA|update-in-batch check gone|SURVIVED a|
|N12|TA|second challenge overwrites first|SURVIVED a|
|N13|TA|assign data in any phase|SURVIVED a|
|N14|TA|reassign without upheld challenge|SURVIVED a|
|N15|TA|only batch 0's data checked|SURVIVED a|
|N16|TA|pass mark `>`|CAUGHT R6|
|N17|TA|unevaluated updates slashed|CAUGHT R3|
|N18|TA|rechallenge while awaiting data|SURVIVED a|
|N19|TA|rounding dust kept|CAUGHT R1|
|N20|TC|challenge seed delay 0|CAUGHT R9|
|N21|VS|`stake()` sets Active|SURVIVED a|
|N22|VS|slasher removal does nothing|SURVIVED a|
|N23|VS|miss epoch not saved|CAUGHT R4, 1 run of 3|
|N24|VS|slash wipes leaving stake|CAUGHT R4|
|N25|VS|slash can end jail|SURVIVED a; caught in 1 of 3|
|N26|EM|epoch counter not reset|CAUGHT R12|
|N27|EM|`emissionAtEpoch` off by one|SURVIVED u (view)|
|N28|EM|funded flag on caller|CAUGHT R12|
|N29|FR|`routeFeeDIN` wrong amount|SURVIVED c: no contract calls it|
|N30|FR|ETH split ceiling gone|SURVIVED b|
|N31|DC|mint cap per purchase|SURVIVED u|
|N32|DC|sweep half|CAUGHT R1|
|N33|MR|proprietary fee too low|SURVIVED a|
|N34|MR|manifest written to wrong model|SURVIVED u|
|N35|MR|update change kept|SURVIVED a|
|N36|MR|same pair approved twice|SURVIVED u|
|N37|TR|INZ withdrawal to caller|SURVIVED a|
|N38|TR|ETH withdrawal sends all|SURVIVED a|

## Holes (a), worst first

Hand-played tests (`poc/Proof.t.sol`) confirm ten: N1, N2, N3, N11–N14, N18, N21, N22. Each fails on clean contracts and passes with the bugs planted. The rest I judged by reading.

1. **N1 (R9/R10):** a stranger rewinds a running round. In `SystemRound._lockSeed`, after success, and at random later: `_mustFail(lockAuditSeed/lockAggSeed, …SeedAlreadyLocked)`; state unchanged.
2. **N13, N14 (R10):** [shortened] with these bugs planted, the owner can replace test data once scoring has begun. Check that it is refused.
3. **N21, N25 (R2):** jailed or leaving people can work. `_moveStake` never stakes in jail or while leaving. Do both, then compare `isValidatorActive` with `_canWork`. For N25, add a fixed case: a slash during jail (seen twice in 60 games, once with enough stake left to matter).
4. **N12, N18 (R1):** a bond vanishes; the pot is cut twice. In `_dataDispute`, a second seat must get `TA_DisputeAlreadyActive`, or `TA_BatchPendingReassignment` while `awaitingNewData`.
5. **N11 (R7/R9):** auditors score another batch's update, adding pay weight. `_tryStealSeat` only tries strangers on batch 0. Have a seated auditor commit for batch 1's update: `TA_InvalidModelIndex`.
6. **N2, N3 (R9):** in `_resultDisputeMoves`, relock after `d.seeded` (`TC_DisputeSeedAlreadyLocked`); uphold before seeding (`TC_DisputeSeedNotLocked`).
7. **N37, N38, N35, N33 (R1):** treasury withdrawals, manifest updates and paid proprietary registrations never succeed in the test. Play them in `housekeeping`; compare both balances, change and fee.
8. **N15 (R10):** in `_handOutTestData`, try the flag after every batch but the last.
9. **N22 (R10):** in `SystemBase._tryTakingAModel`, after removal, `own` must fail to slash.

The u-rows need either a check or a line under "Status and limits".

## Lucky catches

- **N23:** caught once, missed in two reruns. Needs a fixed test: misses at two contracts around one escalation.
- **N25:** same; missed twice.
- **N26:** only `IssuanceTest` sees it; games use one-round epochs. Not luck, but the only guard.
- **N4:** right check, misleading text ("without the stake" for a full place limit).

Other messages fit the bug.

[removed: findings held for Abraham, see the hard limits in PROMPT.md]
