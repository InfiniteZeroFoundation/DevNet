I ran all 18 broken tests (each fails with its own issue number), the powers test, 16 random games and the 60-game count. T = `foundry/test/system`.

## SERIOUS

[one finding removed]

2. **R1's exception has no Broken row and no test.**
   - The page promises both. The locked bond (#181) has neither, and came up 0 times in 60 games.
   - The test owner always rules eventually, so "never ruled on" is never played.
   - Fix: add a row and a test.

3. **The #431 row is narrower than what the test excuses.**
   - The row says "only three aggregators sign up". T/SystemRound:766-774 accepts a missing final model whenever people don't cover every batch plus the final one. Eight accepted updates with 9 to 11 aggregators, all present, also end without a model. 62 of 495 finished rounds had none.
   - Fix: "too few aggregators for all batches plus the final one (12 for eight updates)".

4. **R6 says `holds`, but Broken lists R6 under #194**, and a test fails with "R6 #194". Fix: `holds, except #194`, or relabel the row as outside the limit.

5. **Settled things shown as open.**
   - **Stopped rounds** (Mapped "Opening and closing phases", question 5): `gi-abort.md` is merged. Abraham decided on #222 (26 Oct) that anyone may abort after a timeout, funders are refunded, places are released, and those who didn't reveal still pay. The review set 3 days and burns issuance (gi-abort §2.3, §2.6, §5). Still open: whether validators get part of the fee when the owner causes the stall (§2.3). Its header still says "proposal", nothing is built, and `MECHANISM_DESIGN.md` doesn't record it. Fix: move it, drop "once PR #337 is merged", and narrow question 5.
   - **Difference 9:** #454 says it doesn't reopen the round fee. #340 and #424 already give that to the validators who did the work. #454 is about the fee router's treasury. Fix: cite #340/#424 and move it.
   - **Difference 12:** the fixed reward was decided (`MECHANISM_DESIGN.md` §4, §9 item 1). Only its funding is open (#43). Move it.

## SMALL

- **#222 row:** "A year later, the round still can't end" is untrue when people are only temporarily unable to work. They can return and the owner can retry. The test gives up after 12 tries (T/SystemRound:357-358, 733).
- **R10:** "7 of the 24 phase steps" is wrong. The owner also tries `startGI` and `endGI` at the wrong time (T/SystemHandler:662-679), so nine. Of 24, two are seed locks anyone may do. Say "9 of 22".
- **R12:** "only approved models" is tried only with a coordinator address (T/SystemHandler:639), never a pending or rejected model. "For the next round only" isn't true of `IssuanceTest`, which funds rounds 1 to 9 ahead.
- **R8** names #440, but the #440 row says only R5. Add R8.
- **#439 row:** "Not before #181" omits #405 and #434, which the issue also requires.
- **Difference 6:** #181 has an approved staged plan (28 Sep: representative first, then the fresh group). Mention it.
- **Difference 7:** the paper uses the whole *reserved pool*, not "all the test data" (5.2 step 3a).
- **Missing difference:** the paper weights each batch by its number of updates (3.2.1). The reference service uses a plain average (#432).
- **Intro:** each person's stake is compared only at penalties and in housekeeping. After every move it's the total.

## NO MISMATCH

- R2, R4, R7, R9 and R11: claims, limits and exceptions are right, and the checks can fail.
- Broken rows #433, #194, #181, #441, #434, #466, #238 and #440 (apart from R8).
- Differences 1 to 5, 8, 10 and 11, and their section numbers. Questions 1 to 4.
- Other Mapped rows, except that I had no text for #185, #393, #394, #404, #405, #406, #430, #455.
- Player, model, seat and jail numbers; the list of restricted functions.
- Other stuck exits recompute their cause and demand the exact refusal. I found no other hiding place.

[removed: findings held for Abraham, see the hard limits in PROMPT.md]
