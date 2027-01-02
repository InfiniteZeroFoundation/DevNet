# Growing to billions of devices: many rounds, in groups and tiers

**Status:** proposal for review by Abraham and Umer. Nothing here is built. Contract work starts only once the design is agreed and recorded in [MECHANISM_DESIGN.md](MECHANISM_DESIGN.md).

**Direction (Abraham, 2 January 2027):** billions of devices take part *over many rounds*, not all in one. Each round uses a random few thousand. Inside a round, people work in groups, and results are averaged off-chain in tiers. Everything else on this page is a proposal.

This follows the white paper: groups and "a further tier" (3.2.1), "independent groups" for large rounds (9.2), and the design it builds on, which served about ten million daily devices with typically a few hundred in each round, and was built to scale toward billions (section 1).

## Why

Today one transaction sets up every group of the round, and one works out every score. That stops fitting at about 41 groups of three ([measurements](gas-per-transaction.md)). The limit isn't the number of auditors. It is doing the whole round at once.

## The proposal

1. **Each group has its own transactions.** No call goes through the whole round. A round can then have as many groups as it has validators for.
2. **Auditors score, aggregators average.** Scoring needs judgment. An average has one right answer, so several aggregators compute it, seal it and compare, as they do now. No auditors are added for the averaging.
3. **New people for each tier,** drawn only after the tier below is done. Groups can be larger near the top, where a wrong result does more damage. Someone with 20% of the pool controls about 10% of groups of three, 2% of groups of nine and 0.4% of groups of fifteen (paper, 9.1).
4. **The contract never averages.** It compares fingerprints of files. Even a small model is too large for a transaction.

## What one round could look like

An example, not a recommendation: 2,500 updates, in groups of 10 people and 50 updates.

| | |
|---|---|
| Scoring | 50 groups, 500 auditors |
| Averaging | 50 first groups and 1 final group, 510 aggregators |
| Validators in all | 1,010 |
| Rounds for a million devices to take part once | 400, if nobody is drawn twice |
| For a billion | 400,000. One model alone can't do that: it takes many models side by side, and larger rounds |

With today's groups of three, the same round would need 2,500 auditors. So group size matters as much as splitting the work.

**How large can a group be?** Millions of gas to work out the scores of one group, in one transaction. The limit is 16.78.

| People and updates in the group | All accepted | Most voted down |
|---|---|---|
| 10 and 50 | 7.65 | 9.48 |
| 10 and 80 | not measured | 15.12 |
| 10 and 100, the paper's example | 15.20 | **18.89, doesn't fit** |
| 15 and 50 | not measured | 14.12 |

These were measured once, on today's contract with the group size changed in a test. Applying penalties to larger groups wasn't measured.

## What has to be decided

1. **Who takes part when more people want to join than there are places?** Not urgent: first come, first served works for the first rounds. Abraham's view: a person is known by their public key and may use several, as long as their updates improve the model, and the model owner doesn't pick. Fast devices may be the best suited, so their advantage shouldn't be designed away, but the same kind of device shouldn't win every time. A possible middle ground: each device works out for itself, from the round's random number, whether it's invited. Some places go to the first to finish, and the rest are drawn at random from the others that finish in time. If too few finish, more are invited, until everyone may join. The chain then does work for each invited device, not for each device that exists. Details, a rough simulation and what to watch for: [#483](https://github.com/InfiniteZeroFoundation/DevNet/issues/483).
2. **How large is a group, in each tier?** Larger is safer and costs more.
3. **How many updates in a round?** More means fewer rounds, but more validators at once.
4. **What if one group doesn't finish?** Today it stops everyone ([#222](https://github.com/InfiniteZeroFoundation/DevNet/issues/222)). With hundreds of groups, one failing becomes normal. Should the round go on without it, or redraw it?

## What has to work first

- Honest aggregators get exactly the same file on different machines ([#405](https://github.com/InfiniteZeroFoundation/DevNet/issues/405)).
- A disputed average is settled by computing it again, not by the model owner's word ([#181](https://github.com/InfiniteZeroFoundation/DevNet/issues/181)).
- Each result counts by the number of updates behind it ([#432](https://github.com/InfiniteZeroFoundation/DevNet/issues/432)).
- There is room in the contracts for the change ([#201](https://github.com/InfiniteZeroFoundation/DevNet/issues/201)).

## What this doesn't solve

- **Many transactions.** An auditor sends two for each update they score: 100 in the example. Sealing a whole group's scores at once would cut that.
- **Fees for people with data.** Each update is still a transaction somebody pays for ([#416](https://github.com/InfiniteZeroFoundation/DevNet/issues/416)).
- **Diversity by itself.** A wide draw brings in different people, but the model owner's test data decides whose updates count. If that data is narrow, unusual but honest updates are turned away ([#406](https://github.com/InfiniteZeroFoundation/DevNet/issues/406), [#455](https://github.com/InfiniteZeroFoundation/DevNet/issues/455)).
- **Learning.** Whether a model learns as well from a few thousand devices a round, with very different data, has to be tested with real training.
