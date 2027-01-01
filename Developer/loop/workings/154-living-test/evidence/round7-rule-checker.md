I checked this by reading only; nothing was run.

## SERIOUS

**1. R10: "Nobody can… act outside a phase" is not fully tested.** Sealing (commit) is tried too late, twice, in the wrong round and by strangers. It is never tried **before** its phase opens. A contract that accepted seals early, for example right after the seats are drawn, would pass. Fix: a seated person tries to seal in `AuditTestDataAssigned`, `T1nT2Bcreated` and `T1AggregationDone`. Or state the limit in the cell.

**2. R4: "by the set amount" has an unstated limit.** A penalty is capped at what the person still has (DinValidatorStake.sol:717-724). The test's books apply the same cap. [shortened] Fix: add "or all that is left".

**3. Question 5: "The rest of stopping a round is decided" is too strong.** The policy is decided (#222), and the review answers are in gi-abort.md §5. The timeout value is still an open parameter decision (#155): ROADMAP.md:26, gi-abort.md §2.6. The design note still says "proposal for review", with contract work starting only once it is agreed and recorded in MECHANISM_DESIGN.md. I found no abort entry there. Fix: "The policy is decided; the final timeout (#155) and recording the design are not."

## SMALL

**4. Broken intro: "Three cases have only a count" is wrong.** At least two more #440 cases have no test of their own: updates that have a batch but don't get two scores, and enough updates sent but too few passing. "Too few still able to work at the draw" shares a label with "too few signed up". Two of the counts may be zero. Fix: list the cases, say which share a count, and say which may be zero.

**5. Broken, #194 row.** The "false result stays in the model" half is tested with three cheats and no honest dissenter, not "two cheats outvote an honest person". The behavior is the same. Fix: one clause in the row.

**6. R6 exception #194.** It falls outside the rule's own condition ("when most of a batch is honest"). R3 handles the same case as "outside that limit". Fix: use R3's wording.

**7. Numbers I couldn't confirm.** "About one finished round in eight" depends on a run.

## NO MISMATCH

- **Rules:** R1, R2, R3, R5, R7, R8, R9, R11 and R12 match the test, with their stated limits.
- **R10, the rest:** the 22 owner steps, the other-round list and the restricted-function list are complete.
- **Broken rows:** all match their issues. Apart from items 4 and 5, they match their tests.
- **Numbers:** 23 validators, 8 people with data, 2 and 5 models, 3 points, and twelve aggregators for eight updates are all right.
- **Exits and tolerances:** I found no "stuck" exit that hides a new bug. Each requires the exact refusal and a matching cause in the test's own books. The pay tolerance is only a few wei.
- **Mapped, and paper differences 1-13:** true, and the sections are right.

[removed: findings held for Abraham, see the hard limits in PROMPT.md]
