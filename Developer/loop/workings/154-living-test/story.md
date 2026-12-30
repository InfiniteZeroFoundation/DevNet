# The living test (#154, #36)

**Status: working.** The test is built, all checks pass, and the critics' last findings are fixed. A fresh critic still has to confirm those last fixes, so it isn't called proven.

## The problem

The project has many tests of single parts. None of them played the whole network for several rounds, with people who go missing, cheat, leave or disagree. So nobody could say which of the network's basic promises hold when everything runs together.

## What was built

A game in [`foundry/test/system/`](../../../../foundry/test/system), on the branch [`loop/154-living-test`](https://github.com/InfiniteZeroFoundation/DevNet/tree/loop/154-living-test). It started from `develop` at `911042e`. No contract was changed.

- All seven shared contracts and up to five models. 23 validators, 8 people with data, one model owner, the representative.
- Eight kinds of moves in random order, 150 per game.
- The test keeps its own books of money, stake, places and answers, and compares them with the contracts.
- [Twelve rules](../../system/RULES.md) in plain English, and 18 tests that show where today's code breaks them.

## What we learned about the network

1. With enough people present, rounds do finish. In 60 games: 700 rounds started, 495 finished, 433 of them with a new model.
2. All 205 rounds that stopped did so for a reason already on the team's list: silent people (#222) or too few accepted updates (#440).
3. Money, stake, pay and issuance added up in every game.
4. Two things were new, and are now on GitHub: some updates are never scored and nobody is told ([#466](https://github.com/InfiniteZeroFoundation/DevNet/issues/466)), and a round with no updates at all also freezes ([comment on #440](https://github.com/InfiniteZeroFoundation/DevNet/issues/440#issuecomment-8215130871)).

The game is rougher than real life on purpose, so these numbers say what can happen, not how often it will.

## The rounds of checking

**Round 1. Biggest gap: the test missed most planted bugs.** A fresh agent planted 48 small bugs in a scratch copy. 14 were caught, two of those only by luck. The test tried few forbidden actions, and some checks could never fail. The aims critic blocked the rules page: it presented today's code as if it were the design, and claimed more than was tested.
*Fixed:* every function only an owner or another contract may use is now tried by strangers. Draws, seats, bonds, fees and issuance are checked against the test's own numbers. The page was rewritten.

**Round 2. Biggest gap: no evidence to read, and claims still too wide.** Of 45 planted bugs (those missed or caught by luck before, plus 8 new ones), 42 were caught. The aims critic still blocked, over three points of wording and one exception.
*Fixed:* the wording, a control test that must pass, a script that checks each known problem still fails for its own reason, and this folder.

**Round 3.** The aims critic no longer blocks. The rule checker found nothing empty, but listed claims that were a little too wide and two checks to add. All were fixed or written down as limits. Nobody has checked these last fixes yet.

## Still open

- Three planted bugs get through: a score exactly at the penalty limit, misses counted across two contracts after a jail, and taking stake out while banned.
- 11 bugs that round 1 caught weren't planted again after the changes.
- The limits column in the rules page lists what isn't tried, such as opening an answer after its phase, and which updates go to which batch.
- Before this goes to `develop`, its checks must leave out `KnownBroken`, or they turn red.
- Nothing here trains a real model or uses the command-line tool. That is the next pieces' job.

## Run it again

```bash
git checkout loop/testnet
bash Developer/loop/setup.sh
export PATH="$HOME/loop-tools:$PATH"
cd foundry
FOUNDRY_INVARIANT_RUNS=2560 forge test --use "$HOME/loop-tools/solc" --offline --match-path 'test/system/*' --no-match-contract KnownBroken -vv
bash ../Developer/loop/system/check-known-broken.sh
```

## Evidence

- [`gates.txt`](evidence/gates.txt), [`living-test.txt`](evidence/living-test.txt) and [`known-broken.txt`](evidence/known-broken.txt): the last results, with commit and commands
- [`round2-planted-bugs.txt`](evidence/round2-planted-bugs.txt) and the script that plants them, [`planted-bugs.py.txt`](evidence/planted-bugs.py.txt)
- the critics' reports, as written, by round. Two findings were removed under the loop's rule on what may be public
