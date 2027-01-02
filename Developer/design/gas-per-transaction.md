# Does each step of a round fit in one transaction?

**Status:** measured on 2 January 2027, on `develop` at `475a212`, for [#402](https://github.com/InfiniteZeroFoundation/DevNet/issues/402). It also informs [#78](https://github.com/InfiniteZeroFoundation/DevNet/issues/78).
**Test:** [`foundry/test/GasPerTransaction.t.sol`](../../foundry/test/GasPerTransaction.t.sol)

## The answer

**Not at the sizes the contracts allow.** They accept 300 auditors, 300 aggregators and 10,000 updates in a round. With 300 auditors:

- with **125 updates or more**, the call that gives auditors their work doesn't fit, even if everyone is present and honest. With 135 auditors, that happens from 134 updates;
- if the auditors miss a score, the round can stop later, when penalties are applied: from **92 updates** in the worst case we found, or **86** if the model owner has switched on an extra penalty that is off by default.

Nobody has to attack for the first to happen: a popular model is enough. The round then waits, and the contracts have no way to end it ([#222](https://github.com/InfiniteZeroFoundation/DevNet/issues/222)). It can go on only if many auditors leave: the draw then makes fewer batches. With 500 updates it fits once 200 of the 300 are gone (14.58 million). Fewer updates are then scored, and nobody can make auditors leave.

This answers part of a question the white paper asks the test networks to answer: how far rounds can grow (Table 8, "Time and cost").

**Words.** *Gas* measures the work a transaction asks the network to do. A *round* is one cycle of training, scoring and combining. An *update* is what one person's training adds. *Auditors* score updates. *Aggregators* combine the accepted ones, first in many small batches and then in one *final batch* that makes the new model. A *batch* is three people, and up to three updates. Someone *jailed* can't take part for a week.

## The limit

A transaction on OP Sepolia may ask for at most **16,777,216 gas**, and is rejected if it asks for more ([EIP-7825](https://eips.ethereum.org/EIPS/eip-7825), [OP Stack](https://docs.optimism.io/op-stack/features/osaka-on-l2)).

Some gas is refunded afterwards, but the sender must still ask for the full amount. So a receipt can look safe when the call isn't. The tables show the smallest amount to ask for that works.

## The numbers

300 auditors and 300 aggregators. Millions of gas. **Bold: doesn't fit.**

| Call, and what it does | 100 updates | 500 | 1,000 | 2,000 | 10,000 |
|---|---|---|---|---|---|
| `createAuditorsBatches`: draw who scores what | 14.16 | **37.78** | **38.31** | **39.47** | **52.13** |
| `setTestDataAssignedFlag`: check that each batch has test data | 0.12 | 0.27 | 0.27 | 0.27 | 0.27 |
| `closeLMsubmissionsEvaluation`: work out every score | 8.01 | **24.17** | **24.17** | **24.17** | **24.17** |
| `autoCreateTier1AndTier2`: draw who combines what | 11.78 | **31.16** | **32.56** | **35.38** | **57.72** |
| `finalizeT1Aggregation`: count the first tier's results | 5.64 | **16.97** | **16.97** | **16.97** | **16.97** |
| `slashAuditors`, first time | 14.12 | **42.53** | **42.53** | **42.53** | **42.53** |
| `slashAuditors`, worst | **18.28** | **55.19** | **55.19** | **55.19** | **55.19** |
| `slashAuditors`, worst, score check on | **19.22** | **58.00** | **58.00** | **58.00** | **58.00** |
| `slashAggregators`, first time | 6.25 | **18.19** | **18.19** | **18.19** | **18.19** |
| `slashAggregators`, worst | 7.65 | **22.33** | **22.33** | **22.33** | **22.33** |
| `releaseGIRegistrationSlots`: give back everyone's place | 6.88 | 6.88 | 6.88 | 6.88 | 6.88 |

On the real network, a round waits at the first call that doesn't fit. The test lets it go on, so that the others can be measured too.

**What each row assumes**

- *Drawing who scores what:* everyone who isn't needed has asked to leave since signing up, so replacements have to be searched for. From 299 updates, everyone is needed, so nobody leaves.
- *Working out scores:* all three auditors score each update, and two of them vote against it.
- *Drawing who combines what:* every scored update is accepted.
- *Counting results:* all three people in each batch have a different result.
- *`slashAuditors`* applies penalties to auditors. Here each one with a seat leaves out their last score. *`slashAggregators`* does it for aggregators: in each batch, one doesn't answer and one has another result.
- *First time:* nobody has missed anything before. Everyone asks to leave once their work is done, so a penalty comes out of two pots.
- *Worst:* the same, and everyone was jailed once because of another model, came back, and then missed five times in other models within a week. It's the most expensive history we found, not a proof that none is worse.
- *Score check on:* the model owner has also switched on penalties for scores far from the middle (`setS3SlashingEnabled`). It's off by default.

Most rows stop growing at 299 updates. 300 auditors make at most 100 batches, and 100 batches score at most 300 updates. The rest are never scored ([#466](https://github.com/InfiniteZeroFoundation/DevNet/issues/466)).

In the rows for 500 and more, all 300 scored updates are accepted, except where auditors miss a score. Combining those takes 100 batches and all 300 aggregators. Nobody is left for the final batch, and the round ends without a model ([#431](https://github.com/InfiniteZeroFoundation/DevNet/issues/431)).

These calls loop too, but over one batch, or once over the 300 aggregators. They fit:

| Call, and what it does | Millions of gas |
|---|---|
| `resolveDispute`: accept a challenge and draw three new people | 2.44 |
| `assignAuditTestDataset`: give one batch its test data | 0.50 |
| `reassignAuditTestDataset`: the same, after a lost challenge | 0.48 |
| `settleRecomputation`: penalize three people for a false result | 0.23 |
| `expireDispute`: penalize three people who didn't recompute | 0.21 |
| `finalizeT2Aggregation`: count the final batch's results | 0.21 |
| `revealAuditScore`: open one score | 0.20 |

The two test-data calls grow with the size of the data the model owner sends. Measured with the sizes `dincli` sends.

## Where it stops

300 auditors, millions of gas:

| | Largest round that fits | The next one |
|---|---|---|
| Drawing who scores what, everyone present | 124 updates: 16.66 | 125 updates: 16.97 |
| The same, and many have left since signing up | 121 updates: 16.61 | 122 updates: 16.91 |
| Penalties for all auditors, first time | 118 updates: 16.66 | 119 updates: 17.08 |
| The same, worst | 91 updates: 16.64 | 92 updates: 17.17 |
| The same, worst, score check on | 85 updates: 16.33 | 86 updates: 16.88 |

## What each option would mean

This page doesn't choose. People have to, and they also have to decide how much room to leave. #402 asks for a safety margin; the numbers above have almost none.

Every option needs new contract code, because the limits are fixed in it. Each model has its own copy of these contracts, which can't be upgraded. So models that exist keep today's limits until their owners deploy again.

| Option | What it does | What it costs |
|---|---|---|
| Accept fewer updates | With 300 auditors, at most 91, or 85 with the score check on | Turns away people with data. A low cap is also easy to fill with junk, which is the worry in #402. The list of allowed people that #402 mentions would help, but then not everyone can join |
| Accept fewer validators | Not enough alone. With 10,000 updates, even 60 auditors and 75 aggregators don't fit: drawing who combines what needs 34.25, and drawing who scores what 22.03 | Fewer independent checkers, and fewer updates scored |
| Both | For example, 60 auditors, 75 aggregators and 1,000 updates: everything fits, the largest at 11.69. The round ends with a model if at least 63 aggregators take part | Both of the above. 60 auditors score 60 updates, and the other 940 are never scored |
| Split the work over several transactions | Could keep the sizes the contracts accept today | More code, and there's little room left in the contracts ([#201](https://github.com/InfiniteZeroFoundation/DevNet/issues/201)). Each half-done step has to be safe |

`MECHANISM_DESIGN.md` 5 solved a similar problem for payouts by letting each person claim their own share.

## Measure it yourself

On a clean Linux machine, from the repository root (Foundry 1.7.1 and Node 20, as in CI):

```bash
git submodule update --init --recursive
cd foundry && npm ci
forge test --match-contract GasPerTransaction -vv     # about 3 minutes, after the downloads
```

It plays real rounds and compares each number with the one written in the test. It fails if one is more than 1% off, or if a call that used to fit no longer does, or the other way round. That means the contracts changed: update the test and this page together. Nothing compares this page with the test by itself.

For any other size, without comparing:

```bash
RECORD=true N=2000 PLAY=0 AUDITORS=90 AGGREGATORS=93 forge test --match-contract '^GasPerTransaction' --match-test test_anySize -vv
```

| `PLAY` | |
|---|---|
| 0 | Everyone answers |
| 1, 2, 3 | Auditors miss a score: first time, worst, worst with the score check on |
| 4, 5 | Aggregators: first time, worst |

Measured this way, once, and not checked by the test: the `slash` rows for 1,000 updates and more (`PLAY=1` to `5`), and the 34.25 and 22.03 above (`N=10000 PLAY=0 AUDITORS=60 AGGREGATORS=75`).

**Limits of these numbers**

- They hold for the default settings. The representative can change how misses are counted (`setS5GlobalParams`, `setS5RecidivismParams`), and a longer memory makes penalties dearer. Turning penalties down makes them cheaper.
- Only today's batches of three are measured. The contract's comments mention 10 auditors and 100 updates. Each of those batches would cost far more.
- Fees aren't included. The cost of publishing data to Ethereum and the operator fee are paid in money and don't count toward this limit.
- Transactions sent from Ethereum itself [have their own, separate limit](https://docs.optimism.io/op-stack/features/osaka-on-l2), so this one doesn't apply to them. We haven't tested whether a stopped round could go on that way.
- Claiming from `DinFairLaunchDistributor` also loops, over a proof the caller sends. It grows very slowly with the number of people, and wasn't measured.
