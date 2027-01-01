# Words we use

Each role has one name here, and we use it everywhere. This page also shows how the names match the [white paper](https://github.com/InfiniteZeroFoundation/White-Paper).

## Roles

| Role | What they do | Stake | In the white paper |
|---|---|---|---|
| **Client** | Trains a model on their own data and submits the update, never the raw data. [Guide](roles/clients.md) | None | Participant |
| **Auditor** | Scores clients' updates on the model owner's test data, before anything is combined. Drawn at random into batches. [Guide](roles/auditors.md) | Required | Auditor |
| **Aggregator** | Combines the approved updates, in two tiers (T1, then T2). Drawn at random into batches. [Guide](roles/aggregators.md) | Required | Aggregator |
| **Validator** | The name for auditors and aggregators together. It is not a third role | Required | Validator |
| **Model owner** | Brings the model and the test data, funds each round, and opens and closes its phases. [Guide](roles/model-owner.md) | None | Model Owner |
| **DIN-Representative** | Deploys the shared platform contracts, approves models, and authorizes their contracts. [Guide](roles/dinrep.md) | None | Protocol representative |

One address can't be both an auditor and an aggregator in the same round. The contracts refuse it.

## Auditor or evaluator?

Ours are **auditors**. We don't call them evaluators, because other projects use that word for something different. When we write about another project, we keep its own word for its own role.

| | Who checks the work | How |
|---|---|---|
| **InfiniteZero: auditors** | Staked validators, a separate role from clients | Drawn at random. Each update is scored on its own before it is combined, and the batch's median score counts |
| **[BlockFLow](https://arxiv.org/abs/2007.03856): evaluators** | The participants themselves | Everyone scores everyone else's update, using their own data |
| **[Rizemind](https://docs.rizemind.ai/): evaluators** | A role named in its contracts. In its public Python package (0.0.3), the scoring is done by the server running the round, or by the connected training clients. The role isn't checked | Updates are combined in groups and each group is scored, to work out what each trainer added |

"Evaluate" as an ordinary verb is fine: auditors evaluate updates.

## Other terms

| Term | Meaning |
|---|---|
| **Global iteration (GI)** | One training round, from funding to the new global model and the settlement of its pool |
| **Batch** | A group of validators drawn to do one share of a round's work |
| **Update (local model)** | What a client submits after training |
| **Global model** | The shared model that a round produces |
| **T1 and T2** | The two tiers of combining. T1 batches each combine a share of the approved updates. T2 combines their results |
| **DIN** | The staking token in the code today. The white paper calls it INZ |

For fees, issuance, contribution, gas and slashing, see [Terms](getting-started.md#terms) in the getting-started guide.
