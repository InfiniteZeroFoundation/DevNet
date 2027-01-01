I read the whole test, the page, the relevant contract code, and every issue the page relies on that was supplied. Nothing was run.

**SERIOUS**

1. **R4, "by the set amount", source `MECHANISM_DESIGN.md` 4. Status: `holds, except` #434, #439.** That section sets the score-deviation penalty as "Partial → Full on repeat" (MECHANISM_DESIGN.md:79). The code takes the full minimum stake on the first offence. The test expects that same amount, so it confirms the code and not the cited decision. Difference 7 says only that the penalty is off. This is the milder kind of serious, because it is off by default. Fix: add to R4 and difference 7: "when on, it costs the full minimum at once; the design says part first, full on repeat."

I found no exit or tolerance in the random game that clearly hides a new bug. Each "stuck" exit first checks for the exact refusal. [one sentence shortened]

**SMALL**

1. **R2, bans "played by hand only, outside a round"; Mapped, "Bans during a round… not done yet".** The #470 test bans a seated aggregator mid-round (KnownBroken.t.sol:292-307).
2. **That Mapped row says "Can be played here"**, but the legend defines `mapped` as "can't be tested here yet". Fix: "not tested here yet".
3. **Intro, "the message starts with its number".** Some checks have no message (RareCases.t.sol:45, LivingTest.t.sol:187), nor do the `expectRevert` checks.
4. **R10, work for the round before or after is tried "for every function that belongs to one round".** Sealing and opening scores are tried only for the round before (SystemHandler.sol:923-940).
5. **R10, everything restricted is tried "but not upgrades".** The test also leaves out `DinFairLaunchDistributor` (SystemPowers.sol:17-19).

**NO MISMATCH**

- Words, commands, player counts, and the 22 phase steps (20 in the table, plus `startGI` and `endGI`).
- R1, R3, R5-R9, R11, R12.
- Every Broken row against its test and issue, including #470.
- All 16 differences apart from the gap in 7: section numbers, quotes, and decided versus open. All six questions.

Not verifiable from this copy: "About one finished round in eight", and #185, #393, #394, #404, #405, #406, #455, #461 and PR #430 as sources.

[removed: findings held for Abraham, see the hard limits in PROMPT.md]
