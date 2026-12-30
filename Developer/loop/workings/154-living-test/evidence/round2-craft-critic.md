Read only, nothing run. The files are uncommitted working-tree versions, and SystemPowers.sol is untracked.

**1. Clear rules: YES**
Ours (RULES.md): "A bond is returned or forfeited once"
Theirs (invariants_FaultDisputeGame): "FaultDisputeGame always returns all ETH on total resolution"

**2. Honest limits: YES, with one false claim (smaller gap 1)**
Ours (RULES.md): "The owner always rules truthfully on challenged results here (#181 is about that trust)."
Theirs (EigenLayer README): "Currently, the `IntegrationDeployer` contract is pretty messy."

**3. Tests of failure: YES**
Ours (SystemPlayers.sol): "Missing, // registers, then never shows up"
Theirs (FaultDisputeGame.t.sol): "function test_move_gameNotInProgress_reverts()"

**4. Always-true checks: YES**
Ours (LivingTest.t.sol): "function invariant_theRulesAlwaysHold()", 150 random moves per run. Only money, stake, places and issuance are checked after every move, and RULES.md says so.
Theirs (invariants_OptimismPortal2): "A block never publishes more deposit gas than `maxResourceLimit`."

**5. Presentation: NO**
Ours (README.md): "`workings/`: for each piece, the story, every round, and the raw evidence". That folder doesn't exist.
Theirs (EigenLayer README): "Local: `forge t --mc Integration`"

**BIGGEST GAP: there is no evidence to read.**
- README promises `workings/` (missing) and a LOG that records "what happened each session". LOG.md holds only its header.
- RULES.md defines `holds` as "tested every night", but no recorded run backs that. An outsider can't see commit, run count, seed, event counts or the known failures.

Smallest change: add one LOG entry and one `workings/` page, linked from the top of RULES.md. Include:
- commit, Foundry version, exact commands and run count
- the `mostRounds` count table
- the KnownBroken output, one failure message per test

**Smaller gaps**
1. **An undisclosed exception.** RULES.md R5 says "If a round stops for any other reason, the test fails." But SystemRound.sol lines 677 and 691 accept "stuck: too few aggregators" as known. That case has no issue number, no row under Broken, no KnownBroken test, and no line in the `mostRounds` table. Add the row and a test, or make it fail.
2. **Known failures can fail for the wrong reason, or go stale.** `gates.sh` skips KnownBroken. The passing control only covers a normal round, not the disputes, short sign-ups or odd update counts these tests use. A setup revert looks the same as the real bug. Add a gate that requires each test to fail with its own "R… #…" message, and flags any that pass.
3. **Plain `forge test` will be red.** `ci.yml` runs bare `forge test` on pull requests to `develop`, which includes the tests that are meant to fail. RULES.md doesn't warn about this. Say so, and exclude them there before any PR.
4. **RULES.md's commands skip setup.** It never mentions `setup.sh`, submodules or `npm ci`. Add one line. Also say how to replay a failing random game.
5. **Loose labels.**
   - `test_new_everyUpdateIsScored` and "NEWISSUE" need a real issue number.
   - The note "no penalty for the owner: the round was over first (#441)" cites an issue that RULES.md describes as a different problem, an auditor punished after winning. RULES.md lists the owner's case as difference 8, with no issue number.
   - The #194 unfair-penalty note is recorded but missing from the `mostRounds` table, so nothing shows random play ever reaches it.