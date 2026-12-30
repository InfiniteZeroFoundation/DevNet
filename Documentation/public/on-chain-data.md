# What goes on-chain, and what it can reveal

Your raw training data stays on your device. Taking part still leaves records on a public blockchain, which is a shared ledger that anyone can read and nobody can edit or delete. This page lists those records for each role, so you can judge what joining says about you before you do it.

> **Scope:** this page describes the contracts on `develop`. The DevNet on Optimism Sepolia is a test network, but its records are as public and as permanent as on a real one. This is an engineering reading of the code, not legal advice.

## How to read the tables

- **Address.** Your wallet's public identifier (it starts with `0x`). It is not your name. If someone links your address to you, they can read everything it has ever done.
- **Linking.** An address gets linked to a person when, for example, it was funded from an exchange account, appears on a public profile, or was shared with someone. Every transaction also shows the address that sent it, whatever the contract records.
- **Permanent.** An event is written to the chain's log and cannot be removed. A stored value can change later, but its earlier values stay in the chain's history. So every record below is permanent in practice, and the last column says which kind it is.

## Anyone who gets DIN tokens

| Record | Why it is needed | What it can reveal | Permanent |
|---|---|---|---|
| Your address, the ETH you deposited and the DIN minted: `DinCoordinator.depositAndMint` emits `EthDepositAndDINminted`; `DinToken` emits `TokensMinted` and the standard ERC-20 `Transfer` | Accounting for the ETH to DIN exchange | That the address holds DIN, how much it exchanged, and who it sends tokens to or receives them from | Yes (event) |
| Your address and what you claim, if a fair-launch distribution is used: `DinFairLaunchDistributor.claim` emits `Claimed`, and later releases emit `Released` | Pays out an allocation over time | The size of your allocation | Yes (event) |

## Clients

Clients do not register or stake. The first record is the submission itself.

| Record | Why it is needed | What it can reveal | Permanent |
|---|---|---|---|
| Your address, the round (GI), your place in the round's list, the CID (file link) of your model update, and the time: `DINTaskAuditor.submitLocalModel` emits `LocalModelSubmitted` and stores a `lmSubmissions` entry | Auditors need to find and score the update, and the contract allows one submission per address per round | That this address took part in this model's training, in every round it joined. Each model has its own task contract, so the record also shows which model. For a model built on one condition, joining can suggest you hold that kind of data | Yes (event and stored value) |
| The outcome for your update: whether it passed the basic check, was scored, was approved, and its final score from 0 to 100. It is stored with the submission and readable through `getClientModels` | Decides which updates are combined, and sets the reward | How well your update was judged, tied to your address | Yes (stored value, set as the round proceeds) |
| Your reward claim: `claimReward` marks the round as claimed in `rewardClaimed`, and `claimRewards` emits `RewardsClaimed` | Stops double claims and pays out | How much you earned and when | Yes (event and stored value) |

## Auditors

| Record | Why it is needed | What it can reveal | Permanent |
|---|---|---|---|
| Registration for a round: `DINTaskAuditor.registerDINAuditor` emits `DINAuditorRegistered` | Registration is how an auditor enters the round | That the address acted as an auditor in that round | Yes (event) |
| Your encryption public key: `DinValidatorStake.registerEncryptionKey` emits `EncryptionKeyRegistered` and stores it in `encryptionKeys` | Lets the test data be encrypted so only the assigned auditors can read it | A public key tied to your address. It is meant to be public, but it is a stable marker for the address | Yes (event; the stored key can be replaced) |
| Each score, in two steps: `commitAuditScore` emits `AuditScoreCommitted` (a hash), then `revealAuditScore` emits `AuditScoreSubmitted` and `EligibilityVoted` | Commit then reveal stops auditors copying each other | How you judged each model. Over many rounds, how often you agree with the others | Yes (event) |
| Score checks and penalties: `AuditorScoreDeviation` records your score, the median and the gap between them, and `AuditorSlashed` records a penalty | Auditors whose scores stray from the median can lose stake | How far your scores sit from the others', and, if you were penalised, the reason and the amount | Yes (event) |

## Aggregators

| Record | Why it is needed | What it can reveal | Permanent |
|---|---|---|---|
| Registration for a round: `DINTaskCoordinator.registerDINaggregator` emits `DINValidatorRegistered` | Registration is how an aggregator enters the round | That the address acted as an aggregator in that round | Yes (event) |
| Your result, in two steps, for both aggregation levels: `commitT1Aggregation` and `revealT1Aggregation` emit `T1AggregationCommitted` and `T1AggregationSubmitted`. The T2 versions work the same way | Commit then reveal stops aggregators copying each other, and the revealed CID is the result | What you produced, so whether it matched the other aggregators | Yes (event) |
| Penalties: `AggregatorSlashed` | Aggregators who miss a submission or disagree with the consensus can lose stake | That you were penalised, the reason, and the amount | Yes (event) |

## Validators (auditors and aggregators)

Both roles stake DIN in `DinValidatorStake`.

| Record | Why it is needed | What it can reveal | Permanent |
|---|---|---|---|
| Staking and leaving: `stake` emits `ValidatorStaked`, `unstake` emits `ValidatorUnstakeRequested`, and a withdrawal emits `ValidatorWithdrawalClaimed`. Your current stake and status are readable in the public `validators` mapping | The stake is what can be lost as a penalty | How much DIN you hold in stake, and when you leave | Yes (events; the stored values change, their history stays) |
| Penalties and standing: `ValidatorSlashed`, `ValidatorJailed`, `ValidatorBlacklisted`, `S6NoParticipationRecorded` and the escalation events. Each names the validator, and most give a reason code and the contract that applied it | The network needs to penalise missed duties and misconduct | A lasting record of faults, which stays attached to the address after you stop validating | Yes (event) |

## Model owners

| Record | Why it is needed | What it can reveal | Permanent |
|---|---|---|---|
| Registering a model: `DINModelRegistry.requestModelRegistration` emits `ModelRegistrationRequested` (with the requester's address), then `ModelApproved`. Manifest changes emit `ManifestUpdated` with the new manifest CID | The registry is how a model is listed and approved | Who runs the model. Model owners are likely to be known organisations, so this is probably the easiest address to link to a name | Yes (event) |
| Funding a round: `DINTaskAuditor.depositRewards` emits `RewardDeposited` with the depositor and the amount | The reward pool pays the round's participants | Who funded a round and how much | Yes (event) |
| Running a round: each phase change emits `GIStateChanged`, which names nobody. Most phases are opened and closed by transactions the owner sends, so the sender is visible | The owner opens and closes the phases of a round | When the owner acted and how the round progressed | Yes (event) |
| Test-data disputes that go against the owner: `TestDataDisputeUpheld` records an `ownerPenalty` | Owners are penalised for bad test data | That a penalty was applied | Yes (event) |

## Anyone who opens a dispute

| Record | Why it is needed | What it can reveal | Permanent |
|---|---|---|---|
| Aggregation disputes: `DINTaskCoordinator.openDispute` emits `DisputeOpened` with the challenger and the bond. Claiming the bond back emits `DisputeBondClaimed` | A bond discourages groundless challenges | That this address challenged this batch, and what it staked | Yes (event) |
| Test-data disputes: `DINTaskAuditor.openTestDataDispute` emits `TestDataDisputeOpened` with the disputer and the bond. The result is `TestDataDisputeResolvedFalse` (bond forfeited) or `TestDataDisputeUpheld` (bond returned) | Same as above | Whether your challenge was upheld | Yes (event) |

## What the DIN-Representative records

Changes to fees, stake limits, authorised task contracts and similar settings are logged the same way. They describe the network's rules, not participants, but the Representative's own address is visible when it acts.

## Beyond the chain

- **Files on IPFS.** The chain stores only CIDs. A CID is a link that anyone can open, and `dincli` does not encrypt local models before upload or the aggregates that combine them. Anyone who finds a CID on the chain can download the file. Model updates can reveal information about the data they were trained on, so see the note in [Explore DIN with your community](partner-introduction.md). Test data is different: it is encrypted so that only the assigned auditors can read it.
- **Raw data and keys.** Your raw training data is not uploaded or recorded on-chain. Your private key is not recorded on-chain.
- **Tools that read the chain.** Block explorers and indexers show the same records. They add no new information, but they make it easy to search by address.
- **Funding links wallets.** Every transaction costs test ETH for fees. If one wallet pays another's fees, that link is public. Two wallets are only separate if they were funded separately.

## What you can do today

- Use a wallet that has no tie to your name for taking part. `dincli` can keep several named wallets, so you can use a different one for each model or role. See [Wallet Setup](guides/wallet-setup.md).
- Fund each wallet from a different source, and do not reuse a wallet you have used under your own name.
- Before joining a model, ask what a reader could infer about you from the fact that you took part in it.
