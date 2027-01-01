**How checked:** read the page, test, relevant contract code, issues and paper sections, and ran both suites. 19/19 KnownBroken tests fail under their own issue number; the other 15 pass (16 invariant runs, 60 counted games).

## SERIOUS

1. **Broken, #222 and #440: the tests would still fail after the planned fix.**
   - `_tryToEnd` returns as soon as `abortGI` succeeds (`KnownBroken.t.sol:163`). `_isOver` (`:206-208`) then needs the places back.
   - `gi-abort.md` 2.4 says `abortGI` doesn't give places back; a separate `releaseGIRegistrationSlots` call does.
   - So `check-known-broken.sh` would keep printing "OK all still fail" on fixed code.
   - Fix: call `releaseGIRegistrationSlots(1)` as the stranger after a successful abort, before returning.

[one finding removed]

3. **"Each has a test in KnownBroken" is false for more than the one exception named.**
   - "Too few still able to work when seats are drawn" has no test there. It is only a 12-try give-up (`SystemRound.sol:375, 799`), counted under the same label as too few sign-ups.
   - R1's "too few people are left to recount" has no test either. It happened 0 times in the 60 games, and zero is allowed (`LivingTest.t.sol:127-130`).
   - Fix: add two short tests, or name both as exceptions.

4. **Differences 1 lists the treasury's 5% under "Decided, not built yet".** Whether the treasury gets any share of fees is open (#454). Fix: say so and link #454.

5. **Question 5, "The rest of the way out is decided", is too strong.**
   - #440 asks for a quiet round to close normally, not as an abort, and leaves the aggregators' share undecided.
   - The timeout is still an open testnet parameter (`ROADMAP.md:26`, #155).
   - Fix: "The rest of the abort is decided", and add #440's question.

## SMALL

- **R1, "can't be [ruled on] because too few people are left":** the owner can always reject, and the bond is then forfeited (`resolveDispute`, `DINTaskCoordinator.sol:1606`). Only upholding is blocked. Say "can't be upheld".
- **Mapped, "Bans and upgrades … not done yet":** bans are played by hand (`RareCases.t.sol:129`), as R2 says. Say "bans during a round, and upgrades".
- **R10, "act outside a phase":** the count of 22 is right (20 listed, plus `startGI` and `endGI`). But `setTier2Score` is also tied to a phase, and the owner never tries it early. Nor are the four set-up steps retried later. State the limit.
- **Differences 5, "Decided on #222: … (3 days)":** #222 left the number to engineers. The 3 days comes from `gi-abort.md` 2.6 and 5, as a default settable from 1 to 30 days. "Payers get their money back" also needs "less any test-data penalty; issuance is burned" (2.3).
- **`check-known-broken.sh`, "each for its own reason":** it compares issue numbers only. A new bug that freezes an earlier step could still print "#222" or "#440". Say "under its own issue number", or assert the state the round stopped in.

## NO MISMATCH

- **R2, R5–R9, R11, R12:** the checks exist, compare against independent books, and can fail. So do R1, R3, R4 and R10, apart from the items above.
- **Restricted functions:** I compared every one in the nine contracts with `SystemPowers`; none is missing.
- **Broken rows:** otherwise, reasons match the issues and code.
- **Other exits** (`_stuck`, `_whyAbsent`, `_leftOpen`): each checks the exact refusal or the books. I found no other way to hide a new contract bug.
- **Differences 2–4 and 6–13, questions 1–4:** sections and status are right.
- **Numbers:** 23, 8, 2/5, 22, 3 points, and twelve for eight are right. "One in eight" is 62 of 494.
- **Not checkable here:** #393, #394, #404–#406, #455, PR #430 and the `workings/154-living-test` link aren't in the folder.

[removed: findings held for Abraham, see the hard limits in PROMPT.md]
