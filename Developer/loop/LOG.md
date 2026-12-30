# Log

Newest first. One entry per session.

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

