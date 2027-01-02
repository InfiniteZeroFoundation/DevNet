# Does each step of a round fit in one transaction?

**Status:** measured on 2 January 2027, on `develop` at `475a212` (issues [#402](https://github.com/InfiniteZeroFoundation/DevNet/issues/402), [#78](https://github.com/InfiniteZeroFoundation/DevNet/issues/78))
**Test:** [`foundry/test/GasPerTransaction.t.sol`](../../foundry/test/GasPerTransaction.t.sol)

## The answer

**Not at the sizes the contracts allow.** With 300 auditors registered, a round with more than **121** updates can't get past drawing the audit batches. If many auditors miss a score, the limit is **91 to 121** updates, depending on their past. The contracts accept 10,000.

Nobody has to attack for this to happen. A popular model is enough. And a round that stops this way has no way out yet ([#222](https://github.com/InfiniteZeroFoundation/DevNet/issues/222)).

## The limit

A transaction on OP Sepolia may ask for at most **16,777,216 gas**. One that asks for more is rejected ([EIP-7825](https://eips.ethereum.org/EIPS/eip-7825), [OP Stack](https://docs.optimism.io/op-stack/features/osaka-on-l2)).

It counts the gas *asked for*, not the gas on the receipt. Part of what a call pays comes back at the end, but it has to be there at the start. So the table shows the smallest gas limit that works, base cost included.

## The numbers

300 auditors and 300 aggregators, batches of three, worst case for each call. Millions of gas. **Bold: doesn't fit.**

| Call, and what it does | 100 updates | 500 | 1,000 | 2,000 | 10,000 |
|---|---|---|---|---|---|
| `createAuditorsBatches`: draw who audits what | 14.16 | **37.78** | **38.31** | **39.47** | **52.13** |
| `setTestDataAssignedFlag`: check that each batch has test data | 0.12 | 0.27 | 0.27 | 0.27 | 0.27 |
| `closeLMsubmissionsEvaluation`: work out every score | 8.01 | **24.17** | **24.17** | **24.17** | **24.17** |
| `autoCreateTier1AndTier2`: draw who combines what | 11.78 | **31.16** | **32.56** | **35.38** | **57.72** |
| `finalizeT1Aggregation`: count the first tier's results | 5.64 | **16.97** | **16.97** | **16.97** | **16.97** |
| `slashAuditors`: everyone misses one score, for the first time | 13.83 | **41.66** | **41.66** | **41.66** | **41.66** |
| `slashAuditors`: the same, and everyone has missed before | **18.17** | **54.84** | **54.84** | **54.84** | **54.84** |
| `slashAggregators`: two of three in each batch pay, for the first time | 6.05 | **17.61** | **17.61** | **17.61** | **17.61** |
| `slashAggregators`: the same, and everyone has missed before | 7.30 | **21.30** | **21.30** | **21.30** | **21.30** |
| `releaseGIRegistrationSlots`: give back everyone's place | 6.88 | 6.88 | 6.88 | 6.88 | 6.88 |

Once one call doesn't fit, the later ones can't be reached on the real network. The test lets them through so that they can be measured too.

Most rows stop growing at 300 updates. 300 auditors in batches of three make 100 batches, and 100 batches score 300 updates. The rest are never scored ([#466](https://github.com/InfiniteZeroFoundation/DevNet/issues/466)). Only the two draws still go through every update.

These also loop, but over one batch or one list that can't grow further, and they fit:

| Call | Millions of gas |
|---|---|
| `resolveDispute`, when it draws three new people out of 300 | 2.44 |
| `assignAuditTestDataset`, for one batch | 0.50 |
| `settleRecomputation`, three people pay | 0.23 |
| `expireDispute`, three people pay | 0.21 |
| `finalizeT2Aggregation`, one batch | 0.21 |
| `revealAuditScore`, one score | 0.17 |

## Where it stops

With 300 auditors:

| | Largest round that fits | First that doesn't |
|---|---|---|
| Drawing the audit batches | 121 updates, 16.61 | 122 updates, 16.91 |
| Punishing auditors, all for the first time | 121 updates, 16.73 | 122 updates, 17.14 |
| Punishing auditors, all with a past | 91 updates, 16.53 | 92 updates, 17.06 |

## What this means for the fix

This page doesn't decide anything. It shows what each option would have to do.

- **Only allow fewer updates.** With 300 auditors, the cap would be 91, with about 1.5% to spare.
- **Only allow fewer validators.** Not enough alone: at 10,000 updates, 60 of each still don't fit (`createAuditorsBatches` 22.03).
- **Both.** For example, 90 of each and 2,000 updates fit everywhere. The tightest is 16.53, again 1.5% to spare. But 90 auditors only score 90 updates.
- **Split the work over several transactions.** The only option here that keeps the sizes the contracts allow today. It changes the contracts, which have little room left ([#201](https://github.com/InfiniteZeroFoundation/DevNet/issues/201)).

Larger batches, such as the 10 auditors and 100 updates that the contract's comments mention, weren't measured: the sizes are fixed in the code. Each batch would cost far more.

## Measure it yourself

```bash
cd foundry
forge test --match-contract GasPerTransaction -vv
```

It plays real rounds and compares each number with the one above. It fails if one is more than 5% off, or fits where it didn't before. Then the contracts changed: update this page and the test together.

For any other size, without comparing:

```bash
RECORD=true N=2000 PLAY=0 VALIDATORS=90 forge test --match-test test_anySize -vv
```

`PLAY` is 0 when everyone answers, 1 or 2 when auditors miss a score (first time, or with a past), 3 or 4 for aggregators. The punishing rows for 1,000 updates and more were measured this way.

**What isn't in the numbers**

- The fee for publishing data to Ethereum. It costs money, but doesn't count toward this limit.
- People's pasts are written in directly and not played. "Worst" is the most expensive past we found, not a proof that none is worse.
- Transactions sent from Ethereum itself are exempt from the limit. Whether the larger calls could go that way wasn't tested.
