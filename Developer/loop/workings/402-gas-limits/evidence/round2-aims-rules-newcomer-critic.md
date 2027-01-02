I reran the tests in a scratch copy (now deleted): 26 recorded tests pass in about 3 minutes, and 34.16 reproduces. I couldn't check the OP Stack links because docs.optimism.io is blocked here. `second` is unchanged.

## A. AIMS: NO BLOCK
No option decides the protocol. But one cost is hidden (MUST FIX 1) and two claims are too strong (2, 3).

## MUST FIX

1. **Options table (89-92) hides a cost.** Only "Split" says "A contract change". The size limits are also fixed in code: `MAX_LM_SUBMISSIONS` has no setter (`DINTaskAuditor.sol:103`), and the 300s are constants (`:104`, `DINTaskCoordinator.sol:50`). Task contracts aren't upgradeable (#222). Add under line 85: "Every option needs new contract code. Each model has its own copy of these contracts, which can't be upgraded, so existing models keep today's limits until their owners deploy again."

2. **Line 11: the headline 86 needs a setting that's off by default.** The page only says so at line 53. With default settings the number is 92. The owner can also switch the check off mid-round, because `setS3SlashingEnabled` (`:199`) has no phase check. Reword: "if many auditors miss a score, the round can stop later, when penalties are applied: from **92 updates** in the worst case we found, or **86** if the model owner has switched on an extra penalty that is off by default."

3. **Lines 10 and 43: "The round stops there" isn't always final.** `createAuditorsBatches` counts only active auditors (`:933-940`), so it gets cheaper when enough of them unstake. I measured 500 updates with 200 of 300 auditors gone: **14.58M, fits**. Add: "It can restart only if enough auditors withdraw their stake: with 500 updates and 200 of the 300 gone, the draw needs 14.58. Fewer updates are then scored, and nobody can make auditors leave." Add a test for it.

4. **`gas-simulation-network-fee.md:10`: "gas after refunds" is wrong.** `GasSimulation.t.sol` subtracts `gasleft()` readings without `isolate`. That is gas *before* refunds, and it leaves out the 21,000 base cost. Reword: "this page measures at most 30 auditors, and leaves out each transaction's fixed cost."

5. **Line 15: wrong white paper reference.** "Time and cost" and "How far rounds can grow" are in Table 8, which points to 9.2 and 9.4. Section 9.5 only refers back to the table. Use: "(Table 8, 'Time and cost')".

6. **Line 23: "about a quarter more than its receipt shows" can't be rerun.** The test never prints receipt gas. Print it, or cut the figure.

## B. RULES: minor
- **Line 94:** `MECHANISM_DESIGN.md` 5 (134-140) didn't split a loop into pages. It removed the loop: totals build up during the round and each person claims. Its reason was the *block* limit. Reword: "`MECHANISM_DESIGN.md` 5 solved a similar problem for payouts by letting each person claim their own share."
- **Line 124:** `setS5RecidivismParams` also changes how misses are counted (`DinValidatorStake.sol:653`). Name both.
- **#402 step 2** asks for a limit with a safety margin. Line 85 rightly leaves that open, but say: "#402 asks for a limit with a margin; this page gives the numbers, not the margin."

## C. CRAFT AND NEWCOMER
A non-programmer can follow the answer, but gets lost in the tables. A programmer can nearly rerun it.

**Biggest gap:** the page never says what sets the limit, so "With 300 auditors" reads as a problem only for huge rounds. Add after line 11: "What counts is the number of batches, about 41 at most. Each needs three auditors and three updates, so about 126 auditors and 125 updates are enough to reach the limit." Measure 126 auditors first; I derived that figure and didn't run it.

Minor:
- **Line 17:** "round", "jailed", "first tier" and "final batch" are never explained. Add: "A *round* is one cycle of training, scoring and combining. Aggregators work in two *tiers*: many first batches, then one final batch that joins their results. A *jailed* person can't take part for a week."
- **Line 90:** say which call is 34.16: "drawing who combines what needs 34.16, and drawing who scores what 22.03".
- **Line 98:** Node is missing. "(Foundry 1.7.1 and Node 20, as in CI)". Say that 3 minutes excludes downloads.
- **Line 120:** give the exact commands: `N=10000 PLAY=0 AUDITORS=60 AGGREGATORS=63`, and `PLAY=1` to `5` for the `slash` rows.
- **Line 106:** "It fails if one is more than 1% off, or fits where it didn't before" omits the reverse. Use: "or if a call that fitted no longer does, or the other way round".
- **Line 47:** "At 500 and more, everyone is needed" → "From 299 updates, all 300 auditors are needed, so there are no replacements to search for."
- **Line 55:** "stop growing at 300" → "at 299" (two left over still make a batch).

The `Developer/README.md` line is fine.
