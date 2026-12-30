VERDICT: BLOCK. No contract changed, so nothing here harms the protocol today. But RULES.md is what future work gets measured against. It marks some rules `holds` that don't hold, it presents code behavior the paper contradicts as the rule, and three "broken" tests can only go green through the wrong fix.

I read everything and ran no tests. I had no issue tracker, so issue contents are inferred from the page. I also read `foundry/src` and `MECHANISM_DESIGN.md` to confirm what the tests really assert.

## BLOCKING

**B1. R12 enshrines the code's issuance as the design. The paper says otherwise, and this isn't in the differences list.**
- Paper 8.1: "issued on a time-based, network-wide schedule… The amount is fixed per period, whatever the number of models or rounds". Also: "Issuance is never paid to Model Owners or Participants."
- Change, R12: "Issuance follows its schedule, **once a round**, and **stops at the end**".
- Test: `_issue` counts per model (`roundsFunded[m]`), so more models means more INZ. The paper rules that out. It gives no end date either.
- The test then adds issuance to `rounds[m][gi].pool`. With the default split, 60% of that pool goes to people with data (`r.clientPool = … * 6000`). So newly issued INZ reaches Participants and the test passes. Aim 6.
- Differences 1 and 2 mention "one pot in INZ" and "60% of the INZ pot". They don't say that issuance is per model and per round, that it ends, or that it reaches Participants.
- Fix: label R12 "today's code; the paper differs, see below". Add a difference: "Issuance. Paper 8.1: a fixed amount per period for the whole network, to Validators only. The code: per model and per round, stops after a set number, and part of it goes to people with data."

**B2. R3 "Nobody honest is punished, as long as at least two of the three are honest and answer" is marked `holds` and is false inside its own limit.**
- The page says "Outside that limit it is `broken`, below". Two of the broken cases are inside the limit:
  - #181: `test_181` uses `_all(TRUE_RESULT)`. All three are honest and answer, and the recount group still pays.
  - #441: `_score(right)` has two honest auditors answering, and the third, who was right, is punished.
- The living test doesn't fail on #181. It takes the stake with `_penalize(d.fresh[j], MIN_STAKE)` and notes "known unfair penalty".
- A knock-on is hidden too. Someone unfairly slashed or jailed can't work, so they are fined again for a missed duty. The code comment calls that "the price of an earlier one".
- The citation is wrong. Paper 5.1 step 10 and section 6 don't promise this. Step 10 fines missed duties whatever the cause, and section 6 says a Layer 2 sequencer "could delay a Validator's transactions past a phase deadline".
- Fix: narrow it to "An honest answer isn't punished for being different when at least two of the three are honest and answer", and list #181 and #441 as exceptions in the Limits cell. Add the question the aims require: should someone pay for a missed duty they couldn't control (power cut, delayed transaction, unfair jailing)?

**B3. The Model Owner can take honest stake alone. The test never tries it, and the page suggests it does.**
- Paper 8.1: the penalty is for "an aggregate that a **fresh subgroup's recomputation shows** to be false".
- In the code, `settleRecomputation(…, bool confirmed) external onlyOwner` slashes on the owner's word. No recomputed answer is needed.
- In the test the owner always tells the truth: "The owner rules on the challenge truthfully here."
- The page says the owner "sometimes hands in a wrong answer". That covers test data only. R3 and R4 list no such limit.
- Paper 6 admits trust in the owner's rulings. It doesn't say the recompute can be skipped.
- Fix: say in the R3 and R4 limits: "The owner always rules truthfully on challenged results. One who lies can take honest people's stake." Add it to the differences.

**B4. Updates that are never audited are treated as correct and reported nowhere.**
- Paper 4: a system that "audits every contribution". Table 3: "Auditors score **every** update before averaging". 2.1: "Every contribution is judged".
- Test: `n = _min(_batchesFor(r.clients.length), working / 3)`, checked as "R9: wrong number of audit batches".
- Batches hold three updates, so with 4 or 7 updates one is never given to an auditor. With only 3 auditors and 8 updates, five are never looked at.
- The test asserts this as right, with no note, no count and no row on the page.
- The page's #432 row covers only updates already accepted. Its #440 row covers only rounds that freeze.
- This hits exactly the farm, shop or phone user: they train, pay gas, and are silently ignored.
- Fix: add a `broken` row ("Seven updates come in. One is never given to an auditor, and nobody is told"), a KnownBroken test and a `_note` count. Raise an issue if #432 doesn't already cover it.

**B5. Three KnownBroken tests demand a particular fix, and it's the wrong one.** The header says a passing test moves the rule to `holds`.
- Paper 9.2: "it should **end cleanly** and the model carry on from its last good version. How to do that… remains open."
- `test_222_roundEndsWhenABatchDoesNotAnswer` and its final-batch twin require `finalizeT1Aggregation` / `finalizeT2Aggregation` to succeed with **one** answer of three. Paper 5.1 step 8 accepts a result only "once a majority of the batch has revealed". The obvious way to go green breaks the paper. A clean stop would leave them red.
- `test_440_roundEndsWithTwoAcceptedUpdates` requires combining to go ahead. A clean stop fails it too.
- `test_222_roundEndsWhenTheOwnerDisappears` passes on `byRep || byValidator`. Giving the representative a new solo power would turn it green. That breaks aim 5.
- Fix: assert the outcome, not the function. Either the round is over, places can be released and the last good model stands, or the test says "design open, paper 9.2". Drop `byRep` as a way to pass.

**B6. The auditor deviation penalty is off by default, the test accepts that, and the page doesn't say so.**
- Paper 5.1 step 6: "A score that deviates from the median by more than a set threshold is penalized", and "the deviation rule, with stake at risk, is **what holds auditors to it**".
- Code: `bool public s3SlashingEnabled = false`. Test: `if (!far || !models[m].strict) return;`, and only every other model is strict.
- R4 still says "Penalties follow the rules… Paper 8.1 … `holds`".
- Honest auditors in the test also differ by at most 3 points against a threshold of 40, so R3 can't be broken by honest disagreement.
- Fix: add it to the differences, and put both facts in the limits of R3 and R4.

**B7. R4 "by the exact amount… Paper 8.1" contradicts the page's own difference 3.**
- Paper 8.1: proven malice "costs the entire stake and removal". `MECHANISM_DESIGN.md` section 4 also reserves the full slash for this case.
- The test enforces `_penalize(a, MIN_STAKE)`.
- "Half is burned" isn't in the paper either. It says "a share".
- Fix: "by the amount in today's code (a proven false result costs less than the paper says, see difference 3)". Source the half split to `MECHANISM_DESIGN.md` 4 only.

## SERIOUS, NOT BLOCKING ALONE

**S1. #433 is listed as code breaking a rule, but the code follows the paper.**
- Step 8: "a tie goes to whichever tied result comes first". Step 10 slashes anyone "whose result differs from the accepted one".
- #194 is similar: the paper is silent on giving stake back.
- Fix: move both to the questions, or mark them "the paper's own rule causes this".

**S2. R6 "holds when most of a batch is honest" is too strong.**
- Two honest people with one offline is "most honest", yet a cheat can win. That is #433.
- Paper 6 adds "with the honest ones submitting their results". The test counts only people who answered.
- Fix: "when most of a batch is honest and answers".

**S3. A cheat is slashed and still paid a full share. This isn't mentioned.**
- `_earned` pays by `batchesDone` and `scoresGiven`, false answers included. The contract says "whether or not it matched consensus".
- Paper step 11: the fee is shared among "the Validators who did the work".
- R7 says nobody is paid "for nothing".
- Fix: add it as a question.

**S4. "The living test counts how often this happens" (difference 4) is false as shipped.** The note "no penalty for the owner: the round was over first (#441)" isn't in the list `test_mostRoundsReachTheEnd` prints. Fix: add it, or drop the sentence.

**S5. R1 "for every contract separately" is false for ETH.** The test checks `platform + registry` together and `router + treasury` together. Fix: check each one, or say "ETH is checked in two groups".

**S6. R2 overclaims.**
- "Anyone can leave… gets all of it back": stake that is leaving can still be slashed, and the test does so (`leaving[v] -= …`). "Exactly what people put in" ignores penalties.
- `blacklistValidator` "permanently prevents a validator from staking or unstaking". So one account can freeze someone's stake. The paper's list of the representative's powers has no ban.
- "Isn't played" hides that. Fix: "all that's left after any penalty", and add the ban to the differences.
- The seven days aren't in the cited paper sections. Cite `MECHANISM_DESIGN.md` 3.

**S7. R7 "Everyone can collect exactly their share" skips stuck models.** The wind-down does `if (!models[m].stuck) _payEveryone(m)`. Nobody is paid for a stuck round, and the page doesn't say so. Fix: add it to the limits.

**S8. R9 "No update is counted twice" is only true per upload slot.** Every simulated update is unique, so two people sending the same file is never tried. Paper 6 names copied work as the thing that "needs care". Fix: say so in the limits.

**S9. Some broken rows don't break the rule they're filed under.**
- #432 is under R9, but R9 never says every accepted update must be combined.
- #238 is under R12, but R12 never says issuance is only for real rounds.
- Fix: add those words to the rules.

**S10. The most basic rule is missing.** Nothing on the page says raw data must never leave its holder (paper 2.1, 5.1), or that model code runs isolated from the network and wallet keys (5.1). "Anyone can bring a model" is missing too: the game has one owner, open models only, all approved. Fix: add `mapped` rows.

## WRONG OR MISSING REFERENCES
- R11 cites "Paper 4, 5.1". Neither says data holders stake nothing. That is 3.2.4 and the executive summary. One update a round is in Figure 3.
- R9 cites "rule 2, steps 4 and 7". Add rule 3 (fresh, separate draws) and Roles and terms (one address can't hold both roles).
- R10 cites "steps 1 and 6". Add steps 8 and 9 (sealed aggregation) and 8.2 (stopping a model).
- R5 should cite 9.2, "Rounds that stall".
- R3: see B2. R4: see B7.
- All four differences lack paper sections. They are 8.1 with 5.1 step 1; 3.4.2 with 5.1 rule 7; 8.1; 5.1 rule 4 with 6.
- Difference 2 is softer than the paper, which says "paid in a stablecoin, **never in INZ**".

## UNCLEAR TO A NEWCOMER
- R3, R4, R5, R9 and R12 are each both `holds` and `broken`, though the page defines these as separate statuses. Add `holds, except…`.
- "Batch", "final batch", "seat", "jail", "places" and "settled" are never explained. One line each would do.
- "checks these rules after every move": only R1, R2, R8 and R12 are checked then. The rest are checked as their step is played.

## THE SEVEN POINTS
1. Raw data: not weakened, but the rule is absent (S10).
2. Open to all: people with data stake nothing, and the test asserts it (`"R11: a data holder had to stake"`). The gas cost is honestly noted (#416). Dropped updates hurt them (B4).
3. Separate checking before combining: tested ("R6: an update that failed was combined"). Fails on "each update" (B4) and on the deviation penalty (B6).
4. Sealed answers: well tested. Penalties people can't control are not fully written down as questions (B2, S1).
5. Solo powers: nothing added in code. B5 invites one, and B3 and S6 leave two unstated.
6. INZ: the gap is not widened in code, but R12 blesses part of it (B1).
7. Only what's true: fails (B2, B3, B7, S2, S4, S5, S6). No promise of privacy or income found.

**Borrowed design:** none seen. **Farm, shop or phone:** still able to take part, subject to gas (#416) and B4.

**To unblock:** fix B1 to B7. B1, B2, B3, B6 and B7 are wording in RULES.md. B4 needs one row, one test and a count. B5 needs changed assertions in four tests: the three in #222 and `test_440_roundEndsWithTwoAcceptedUpdates`.