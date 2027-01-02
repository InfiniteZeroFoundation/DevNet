I ran the suite in a throwaway copy, since deleted: 19 pass, 1 skipped, 3 minutes after compiling. I also ran my own probes there. The worktree is unchanged. "Page" is gas-per-transaction.md, "test" is GasPerTransaction.t.sol.

## A. AIMS: BLOCK until items 1 and 2 are fixed

1. **The "Both" option never produces a global model.** Page:66 says "90 of each and 2,000 updates fit everywhere."
   - 90 aggregators fill 30 T1 batches, leaving no one for T2. My run at N=2000, VALIDATORS=90 gave 30 T1 batches and no T2 batch.
   - Cause: `maxHasT2`, `autoCreateTier1AndTier2` in DINTaskCoordinator.sol. White paper 5.1 step 9 needs T2 to make the new global model.
   - The 500+ columns have the same hole: 300 aggregators make 100 T1 batches and no T2. The test knows (`_hasT2()`, test:325, 392) and skips T2 silently. The page never says so.
2. **The headline states a worst case as plain fact.** Page:8: "a round with more than **121** updates can't get past drawing the audit batches."
   - That holds only if every unneeded auditor unstaked after registering (test:227-238).
   - With everyone present, 122 needs 16.61M and 124 needs 16.66M. Both fit. 125 doesn't (16.97M).
   - So "Nobody has to attack for this to happen" (page:10) is true from 125, not 122.
3. **Options omit their cost to the aims.** The page says it "doesn't decide anything" (62), yet calls splitting "the only option here that keeps the sizes" (67).
   - Fewer updates turns people with data away, against "anyone can take part". It is also cheap to fill a 91-place cap with junk, which is #402's own concern.
   - Fewer validators means fewer independent checkers, and more updates never scored (2.1: every contribution is judged).
   - Say both. Don't pick.

No conflict found on data staying with its holder, sealed answers, who stakes, or INZ use. On penalties, the "past" rows assume honest misses, so say these are liveness penalties.

**9.5:** it helps with Table 8, "Time and cost: how far rounds can grow", but only the gas-limit part. It gives no time, money, energy or single-server comparison. The page never names this question.

## B. RULES

**Wrong or misdescribed**
- **Page:30, "the same, and everyone has missed before."** Not the same. The test also turns on S3 slashing, which is off by default (test:347), and makes everyone unstake 80 of their stake (test:398-405). Page:32 shares the setup.
  - With the past alone, 92 updates need 15.92M and 96 need 16.45M. Both fit; 100 doesn't (16.95M).
  - So 91 (page:8, 58, 64) isn't explained by "depending on their past".
- **Page:31, "two of three in each batch pay, for the first time."** One is missing (partial penalty). The other gave a different result (full minimum stake). Page:86 and the enum name `AggregatorsMissOnce` also call both a miss.
- **Page:78, "compares each number with the one above."** False. No test checks:
  - the 12 punishing cells at 1,000, 2,000 and 10,000
  - 22.03 (page:65)
  - 16.53 for 90 of each (page:66)
- **Page:91, "written in directly".** They come from real `slashPartial` calls by impersonated contracts (test:137-142).
- **Page:10, "no way out yet", against page:92,** which says transactions from Ethereum are exempt and untested. Say "no tested way out". The exemption has no source link.

**Missing against #402**
- Step 2 asks for a cap that fits "comfortably" with "a safety margin". The page gives the bare maximum (1.5% spare), with no margin and no statement that one must be chosen.
- Step 3, the optional client allowlist, isn't mentioned.
- Covered: all five sizes, both named functions, tier creation and slashing.

**Missing against #78 (cited as an issue this answers)**
- The comment asks for execution, L1 data and operator fees to be recorded separately. The page excludes only the L1 fee and never mentions the operator fee.
- The dispute chain is partial: `openDispute`, `lockDisputeSeed` and all test-data disputes are unmeasured. `reassignAuditTestDataset` loops over a batch too, but isn't in the page:39 list.
- Say "informs #78", not that it settles it.

**Conflict with gas-simulation-network-fee.md**
- That page says finalization is "well within block limits" (line 78) and the same of `slashAggregators` (217). Here both exceed the transaction limit at 500.
- It gives `revealAuditScore` as 137,272. This page gives 0.17M. Neither page links to or explains the other.

**MECHANISM_DESIGN.md:** no contradiction. §5 (line 134) already removed per-person loops from settlement for this same reason. Cite it.

## C. CRAFT

- **Newcomer can say what it measures? Yes, mostly.** "Does each step of a round fit in one transaction?" But "update", "round", "auditor", "aggregator" and "gas" are never defined or linked.
- **Limits stated plainly? No.** "'Worst' is the most expensive past we found" hides the S3 switch, the unstaking and the missing T2.
- **Failure cases covered? Partly.** Missed scores, rejected updates, leavers and disputes are. S3 deviation slashing itself is never triggered: "leaves out their last score" is the only auditor fault played.
- **Automatic check? Partly.** "It fails if one is more than 5% off." CI's `forge test` will run it, but nothing compares the page with the test, and 14 published figures have no check.
- **Outsider can find, read and rerun it? No.**
  - No other document links to the page, and it isn't in Developer/README.md's design list.
  - "cd foundry / forge test" omits submodules, `npm ci` and the Foundry version (CI pins v1.7.1).
  - It gives no run time.

**Single biggest gap:** the page checks whether each call fits, not whether the round finishes with a model. That is how it came to offer a setup that never makes one. Assert that a T2 batch exists in any setup called workable, and mark the columns where it doesn't.

**Wording**
- Page:16: "Part of what a call pays comes back at the end, but it has to be there at the start." Try: "Some gas is refunded afterwards, but the sender must still ask for the full amount."
- Page:20: "worst case for each call" needs its assumptions beside it.
- Page:30, 32: "has missed before" should say how often (five times: two in this model, three in others).
- Page:54-58: "121 updates, 16.61" has no unit.
- Page:57-58: "Punishing" and "with a past" sound like criminal records. Try "Applying penalties" and "earlier misses".
- Page:65: "60 of each still don't fit" needs "60 auditors and 60 aggregators".
- Page:86: PLAY numbers 0-4 would read better as a short table.
- Page:43-48: function names have no plain description, unlike the first table.
- Test:36-48: "warm", "isolate" and "1/64" are unexplained. Fine for Solidity readers only.
