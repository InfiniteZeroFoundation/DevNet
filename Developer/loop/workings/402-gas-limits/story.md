# Does each step of a round fit in one transaction? (#402, #78)

**Status: proven**, on 2 January 2027, in one session. This piece measures; it fixes nothing. Proven means that two people who never saw each other's tests got the same numbers, and that the test notices when the contracts change.

## The problem

OP Sepolia rejects a transaction that asks for more than 16,777,216 gas. Some steps of a round go through everyone's work in one transaction. Nobody had measured how large a round can be before such a step stops fitting. The contracts accept 10,000 updates, 300 auditors and 300 aggregators.

## What was built

On the branch [`loop/402-gas-limits`](https://github.com/InfiniteZeroFoundation/DevNet/tree/loop/402-gas-limits), from `develop` at `475a212`. No contract was changed, so nothing changes for money, stake, places, issuance or the next round's software.

- A test, [`GasPerTransaction.t.sol`](../../../../foundry/test/GasPerTransaction.t.sol), that plays real rounds and finds the smallest amount of gas with which each call works.
- A page with the results, [`gas-per-transaction.md`](../../../design/gas-per-transaction.md).
- On `loop/testnet` only: rule R5 now lists #402 under Broken, with a test that fails today.

## What we learned

1. **A popular model is enough to stop a round.** With 300 auditors, it waits from 125 updates on, even if everyone is honest. With 135 auditors, from 134.
2. Applying penalties can hit the limit too, from 92 updates in the worst case we found with today's settings.
3. At 500 updates, five steps of the round don't fit: both draws, working out scores, counting the first results, and penalties.
4. Accepting fewer updates, or fewer validators, or both, would work only with caps far below today's. Every option needs new contract code, and a decision.
5. The gas on a receipt misleads. Some calls need up to 27% more than it shows.

None of this is a new weakness. #402 already says that many updates can stop a round, and that the penalty functions are affected.

## The two measurements

Millions of gas, for the same setups. The second agent wrote its own test from a description, without seeing ours ([its report](evidence/round1-independent-measurer.md), [its test](evidence/IndependentGasLimit.t.sol.txt)).

| | Ours, 100 updates | Theirs | Ours, 500 | Theirs |
|---|---|---|---|---|
| Draw who scores what | 14.16 | 14.16 | 37.78 | 37.76 |
| Check the test data | 0.12 | 0.12 | 0.27 | 0.27 |
| Work out scores | 8.01 | 8.00 | 24.17 | 24.16 |
| Draw who combines what | 11.78 | 11.78 | 31.16 | 31.14 |
| Count the first results | 5.64 | 5.64 | 16.97 | 16.97 |
| Give back places | 6.88 | 6.87 | 6.88 | 6.87 |
| Auditors' penalties, first time | 14.12 | 14.11 | 42.53 | 42.51 |
| Aggregators' penalties, first time | 6.25 | 6.24 | 18.19 | 18.17 |

For the two rows of penalties the setups differ a little: in ours, people leave after their work; in theirs, people have only the smallest stake. Both change a person's status, which costs about the same.

Largest round that fits: 121 updates for the draw when many have left, and 118 for first penalties. Both agree.

The "worst" penalties on the page use a history that a critic found later. That critic's own test gave the same numbers as ours (19.22 and 58.00 with the score check on, 7.65 and 22.33 for aggregators). The calls that handle one batch were measured by us, and only some were measured again.

## The rounds of checking

**Round 1. Biggest gap: our worst cases weren't the worst.** A fresh critic found a history of earlier misses that makes a penalty about 5% dearer. Leaving right after the work also adds to it, and our page didn't say so. Our example of smaller caps (90 validators, 2,000 updates) then didn't fit, and another critic showed that it never makes a model. That critic blocked the page for this and for a headline that mixed "everyone present" with "many have left". Two calls were missing or measured at their cheapest. One of 11 planted changes got past the 5% check.
*Fixed:* all of it. The test now uses the dearer history and compares within 1%.

**Round 2. Biggest gap: words that claimed too much.** Two fresh critics. Nobody could beat a number by 2%, with 1,500 random histories among the tries. The aims critic doesn't block. But the page said that a round "stops" when it can still go on if many auditors leave. It quoted 86 updates without saying that this needs a setting that is off by default. Its new example had no aggregator to spare.
*Fixed:* all of it, with new measurements for leaving and for fewer auditors. One critic's guess, that 126 auditors would be enough to reach the limit, turned out wrong when we measured it: it takes 135. All 11 planted changes are caught. Nobody has read the page since these last fixes.

## Still open

- **For people to decide** (#402): which limit, or splitting the work, and how much room to leave.
- "Worst" means the worst we found.
- Only batches of three were measured. The sizes are fixed in the code.
- The numbers come from a local chain. Nothing was sent to a live one.
- A critic showed two ways the representative could get a stuck penalty step through, by turning penalties down for everyone ([report](evidence/round2-worst-case-critic.md)). Whether that should ever be done is a question for people.
- A critic ran into a ban that freezes the penalty step. That is #470.
