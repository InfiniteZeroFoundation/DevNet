# Log

Newest first. One entry per session.

## 2 January 2027: gas for one transaction (#402, #78)

- **Piece 2, status `proven`.** Branch `loop/402-gas-limits`, merged into `loop/testnet`. No contract changed. [Story and evidence](workings/402-gas-limits/story.md).
- **Found:** with 300 auditors, a round can't give out the auditors' work from 125 updates on, with everyone honest and present. The contracts accept 10,000.
- **Two rounds of checking** (7 sub-agents: 5 measurers and critics on Opus, and 2 that only read web pages. Fable wasn't needed because no contract changed).
  - Round 1: a second agent measured the same things with its own test and agreed within 0.3%, once the setups matched. A critic found dearer penalty histories. The aims critic blocked, over an example that never makes a model.
  - Round 2: nobody could beat the numbers. The aims critic doesn't block. Several sentences claimed too much.
- **Fixed:** all of it. Nobody has read the page since the last fixes.
- **Planted changes:** 11 of 11 noticed.
- **Rules page:** #402 is now under Broken, with its own test.
- **Checks:** all pass on both branches, including 2,560 random games.
- **Raised on GitHub:** [a comment on #402](https://github.com/InfiniteZeroFoundation/DevNet/issues/402#issuecomment-8303442321) with the numbers and the options.
- **Held for Abraham:** nothing new.
- **Later that day, with Abraham:** he said that billions of devices should take part over many rounds. A [design proposal](https://github.com/InfiniteZeroFoundation/DevNet/blob/loop/402-many-rounds/Developer/design/many-rounds.md) is on `loop/402-many-rounds`, not checked by critics. The group sizes in it were measured once ([test](workings/402-gas-limits/evidence/GroupSize.t.sol.txt)).
- **Raised with his agreement:** [#483](https://github.com/InfiniteZeroFoundation/DevNet/issues/483), who takes part when a round is full. Not urgent. Updated after he asked to keep the advantage of fast devices, add diversity and scale to billions ([rough simulation](workings/402-gas-limits/evidence/invitations-simulation.py.txt)).
- **Next session:** piece 3, a whole round on GitHub.

## 1 January 2027: the living test, second session (#154, #36)

- **Piece 1, status `proven`.** Branch `loop/154-living-test`, merged into `loop/testnet`, with the newest `develop`. No contract changed. [Story and evidence](workings/154-living-test/story.md).
- **Five more rounds of critics** (8 sub-agents, all on Opus; Fable wasn't needed because no contract changed).
  - Round 4: a fresh test breaker got 24 of 38 new bugs past the test. A fresh rule checker found five claims that weren't right.
  - Round 5: another got 14 of 20 past it, mostly calls made for another round.
  - Round 6: a third, with bugs picked before looking at the test, got 5 of 20 past it. None was serious.
  - Round 7: the aims critic doesn't block. The rule checker found one thing nobody tried.
  - Round 8: a last rule checker found no gap in the test, one missing line on the rules page, and some wording.
- **Fixed:** all of it. 133 of the 134 planted bugs are caught; the other changes a function nobody calls.
- **Checks:** all pass on both branches, including 2,560 random games.
- **Raised on GitHub:** #470 (banning someone during a round can stop that round from ending).
- **Held for Abraham:** one file. Later that day he decided to post it as open issues: #471, #472, #473 and #474. New findings still go to him first.
- **Also:** the design for stopping a stuck round was merged on 31 December, so piece 6 is now `waiting`, behind the pause and piece 5.
- **Next session:** piece 2, the gas measurements.

## 30 December 2026: the living test (#154, #36)

- **Piece 1, status `working`.** Branch `loop/154-living-test`, merged into `loop/testnet`. No contract changed. [Story and evidence](workings/154-living-test/story.md).
- **Three rounds of critics** (8 sub-agents, all on Opus; Fable wasn't needed because no contract changed).
  - Round 1: the test breaker planted 48 bugs and 14 were caught. The aims critic blocked the rules page. The rule checker found checks that could never fail.
  - Round 2: 42 of 45 planted bugs were caught. The aims critic still blocked, over wording and one exception. The craft critic missed readable evidence.
  - Round 3: the aims critic no longer blocks. The rule checker listed smaller points.
- **Fixed:** every point above, or written down as a limit. The last fixes haven't been checked by a fresh critic.
- **Checks:** all pass, including 2,560 random games.
- **Raised on GitHub:** #466 (some updates are never scored) and a comment on #440 (no updates at all also freezes a round).
- **Held for Abraham.**
- **Next session:** a fresh rule checker and test breaker on the final version. If they find nothing serious, piece 1 is proven. Then piece 2, the gas measurements.

