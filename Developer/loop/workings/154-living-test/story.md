# The living test (#154, #36)

**Status: proven**, on 1 January 2027, in its second session. Proven means that the test does what this page says and catches the bugs planted so far. It doesn't mean that the network has no faults: 20 tests show where it does.

## The problem

The project has many tests of single parts. None of them played the whole network for several rounds, with people who go missing, cheat, leave or disagree. So nobody could say which of the network's basic promises hold when everything runs together.

## What was built

A game in [`foundry/test/system/`](../../../../foundry/test/system), on the branch [`loop/154-living-test`](https://github.com/InfiniteZeroFoundation/DevNet/tree/loop/154-living-test). It started from `develop` at `911042e`. No contract was changed.

- All seven shared contracts and up to five models. 23 validators, 8 people with data, one model owner, the representative.
- Eight kinds of moves in random order, 150 per game, and 20 rare cases played by hand.
- The test keeps its own books of money, stake, places and answers, and compares them with the contracts.
- [Twelve rules](../../system/RULES.md) in plain English, and 20 tests that show where today's code breaks them.

## What we learned about the network

1. With enough people present, rounds do finish. In 60 games: 699 rounds started, 494 finished, 432 of them with a new model.
2. All 205 rounds that stopped did so for a reason already on the team's list: silent people (#222) or too few accepted updates (#440).
3. Money, stake, pay and issuance added up in every game.
4. Three things are now on GitHub that weren't before: some updates are never scored and nobody is told ([#466](https://github.com/InfiniteZeroFoundation/DevNet/issues/466)), and a round with no updates at all also freezes ([comment on #440](https://github.com/InfiniteZeroFoundation/DevNet/issues/440#issuecomment-8215130871)), and banning someone during a round can stop that round from ending ([#470](https://github.com/InfiniteZeroFoundation/DevNet/issues/470); the technical docs already mentioned it).
5. Some findings are held for Abraham and aren't described here.

The game is rougher than real life on purpose, so these numbers say what can happen, not how often it will.

## The rounds of checking

**Round 1. Biggest gap: the test missed most planted bugs.** A fresh agent planted 48 small bugs in a scratch copy. 14 were caught, two of those only by luck. The test tried few forbidden actions, and some checks could never fail. The aims critic blocked the rules page: it presented today's code as if it were the design, and claimed more than was tested.
*Fixed:* every function only an owner or another contract may use is now tried by strangers. Draws, seats, bonds, fees and issuance are checked against the test's own numbers. The page was rewritten.

**Round 2. Biggest gap: no evidence to read, and claims still too wide.** Of 45 planted bugs (those missed or caught by luck before, plus 8 new ones), 42 were caught. The aims critic still blocked, over three points of wording and one exception.
*Fixed:* the wording, a control test that must pass, a script that checks each known problem still fails for its own reason, and this folder.

**Round 3.** The aims critic no longer blocks. The rule checker found nothing empty, but listed claims that were a little too wide and two checks to add. All were fixed or written down as limits.

### Second session, 1 January 2027

**Round 4. Biggest gap: new bugs still got through.** A fresh agent planted 38 new bugs. 24 weren't caught. It also replanted the 11 that hadn't been tried since round 1, and all were caught. Nobody had tried to fix a draw twice, swap test data, open a second challenge, add stake in jail, or score another batch's update. A fresh rule checker found five claims that weren't right, such as a locked bond listed as an exception with no test.
*Fixed:* each of those is now tried. Which updates go to which batch, and who is drawn for a recount, is compared with the draw. Rare cases got their own file, [`RareCases.t.sol`](../../../../foundry/test/system/RareCases.t.sol).

**Round 5. Biggest gap: calls made for another round.** Another fresh agent aimed 20 bugs at the rules that looked hardest to keep. 14 got through, most of them about the wrong round or the wrong moment. A rule checker saw that the "known broken" tests would have kept failing after the planned fix.
*Fixed:* everything that belongs to one round is now tried for the round before or after, and setting a model up twice is refused. The known-broken tests follow the merged design for stopping a round.

**Round 6. An even sample.** A third agent listed 40 small bugs before looking at the test and planted every second one. 15 of 20 were caught, one of them by luck. The five others were medium to very low in weight.
*Fixed:* all six have a check of their own.

**Round 7.** The aims critic doesn't block. It asked for clearer words, and for three more differences from the paper: batches of three, bans, and buying INZ. The rule checker found that nobody tried to seal an answer before its phase.
*Fixed:* both.

**Round 8.** One more fresh rule checker read everything again. It found no gap in the test and no way for it to hide a new bug. It found one missing line, about a penalty that is off by default, and five points of wording.
*Fixed:* all. These are words on the page. Nobody has read them since.

**All the bugs again.** 134 bugs have been planted since round 2. 133 are caught. The last one changes a function that no contract calls. Most were run again after the fixes of rounds 4 to 6, and 20 that were caught in rounds 5 and 6 weren't repeated.

## Still open

- The limits column in the rules page lists what isn't tried: upgrades, most bans during a round, fees and splits that change in mid-game, and how random the draws are.
- A bug nobody has thought of can still get through. In the even sample, one in four did.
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
- [`all-planted-bugs.txt`](evidence/all-planted-bugs.txt): every planted bug and what caught it, and the script that plants them, [`planted-bugs.py.txt`](evidence/planted-bugs.py.txt). Round 2's own results: [`round2-planted-bugs.txt`](evidence/round2-planted-bugs.txt)
- the critics' reports, by round. Findings held under the loop's rule on what may be public were taken out, and each place is marked
