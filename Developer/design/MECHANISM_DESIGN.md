# DIN DevNet 2.0 — Cryptoeconomic Mechanism Design

**Status:** Working design document — immediate requirement for DevNet 2.0
**Owner:** Umer
**Scope:** Consolidated design for staking, slashing, GI pool settlement, scoring/auditing, tokenomics, and fees, organized by network role.
**Roadmap anchors:** P3-4.1/4.2/4.3 (slashing), P3-SCR (scoring), P3-5.1/5.2/5.3 (token utility, emission, fees), P3-DOC2/3/5 (public docs).

---

## 1. Role × Mechanism Matrix

This is the one-page view. Every mechanism below is designed per role — a mechanism that isn't tied to a role and a concrete misbehaviour/contribution is out of scope.

| Role | Stakes? | Slashable? | GI pool share? | Pays fees? | Scored/audited? |
|---|---|---|---|---|---|
| **Client** | No (data contributor, low barrier) | No | No share at launch (#283) | No | ✅ Yes — local model updates scored by auditors |
| **Auditor** | ✅ Yes (validator stake) | ✅ Yes — liveness + correctness | ✅ Yes — share of the GI pool | No | Indirectly — cross-auditor median exposes outliers |
| **Aggregator** | ✅ Yes (validator stake) | ✅ Yes — liveness + correctness | ✅ Yes — share of the GI pool | No | Indirectly — T1/T2 output verifiable against inputs |
| **Model owner** | No (pays instead) | No (loses fees/deposit on abandonment) | Gets the trained model | ✅ Yes — registration fee + per-GI fee deposit (DIN in 2.0; native currency after 2.0) | No |
| **DIN-Representative / DAO** | No | No | Treasury share as configured | No | Governance-accountable, not economically |
| **Treasury** | — | — | Receives network fee split + (decision pending) slashed stake | — | — |

Design principle: **clients face zero economic barrier** (staking clients would kill data-contribution supply; Sybil resistance for clients comes from scoring, not stake). **Validators (auditors + aggregators) face full economic accountability** (stake → slash → GI pool share is their loop). **Model owners are the paying customers** whose fees fund validator participation.

---

## 2. Current On-Chain State (what DevNet 1.0 already has)

Grounding: everything below references `foundry/src/` as of `develop`.

| Mechanism | Implemented today | Gap for 2.0 |
|---|---|---|
| **Staking** | `DinValidatorStake`: flat `MIN_STAKE = 10 DIN`, 7-day `UNBONDING_PERIOD`, pending withdrawals remain slashable, blacklist, slasher registry (task contracts authorized via `DinCoordinator`) | No role-specific stake sizing, no stake-weighted selection, single pending withdrawal only, no delegation |
| **Slashing** | Liveness-only, flat `minStake()` amount: `DINTaskAuditor.slashAuditors` (missed vote), `DINTaskCoordinator.slashAggregators` (missed T1/T2 submission). Slashed stake is decremented in place — it stays locked in the stake contract (de facto burn), no redistribution | No correctness-based slashing, no partial/full tiers, no dispute resolution, no explicit destination for slashed stake |
| **GI pool** | `DINTaskAuditor.totalDepositedRewards` + `RewardDeposited` event — existing identifiers for pool deposits | Align pool funding, per-GI settlement and claims with the fee/issuance split |
| **Scoring** | On-chain: auditor score submission (`setAuditScorenEligibility`), pass-score eligibility voting, `finalizeEvaluation`, `setTier2Score`. Off-chain: BlockFLow-inspired scoring implemented in Python (WP 2.2 ✅, validation pending P3-SCR) | Median aggregation of auditor scores on-chain, contribution accounting, score-deviation detection for auditor slashing |
| **Tokenomics** | `DinToken` minted only via `DinCoordinator.depositAndMint` (ETH → DIN at `dinPerEth = 1,000,000`), owner can withdraw deposited ETH. No cap, no burn, no emission | Supply policy, emission schedule, burn sinks, treasury |
| **Fees** | `DINModelRegistry`: ETH registration + manifest-update fees (open-source vs proprietary tiers), `withdrawFees` to owner | Per-GI service fees, treasury routing, fee splits, dynamic fees, storage cost line item |

---

## 3. Staking — auditors & aggregators

**Goal:** every validator action is backed by capital at risk that exceeds the profit from cheating on one GI.

### Design

1. **Who stakes:** auditors and aggregators only. One stake pool (`DinValidatorStake`) covers both roles — a validator's stake backs whichever role(s) it registers for in a GI. Keep the unified pool for 2.0 (simpler accounting, slashers already wired); revisit per-role pools only if role risk profiles diverge materially.
2. **Stake sizing:**
   - Keep a network-wide `minStake` floor (DAO-settable, replacing the `constant`).
   - Add a **per-model stake requirement** settable by the model owner at task deploy (bounded by DAO min/max) so high-value models can demand more skin in the game.
   - Registration for a GI should check `getStake(validator) >= max(networkMin, modelMin)` — today it only checks activity.
3. **Stake-at-risk accounting:** a validator registered in N concurrent GIs has the same stake backing all N. For 2.0, cap concurrent registrations per validator (e.g., stake must cover `k × slashable-amount` across active registrations) to prevent one 10-DIN stake backing 20 tasks.
4. **Unbonding:** keep 7 days, keep unbonding stake slashable (already correct). Fix the single-pending-withdrawal limitation (queue of withdrawals) as a quality-of-life item, not a blocker.
5. **Selection weighting:** for 2.0, registration remains permissionless above min stake; batch assignment stays random/rotational. Stake-weighted selection is deliberately **not** adopted (it concentrates work in whales and weakens the cross-validator median). Document as a rejected idea.
6. **Sybil bound:** minimum stake × validator-to-participant ratio is the Sybil barrier (Roadmap §5). The DAO parameter set must include both.

### Parameters (DAO-settable via P3-5.1 governance hooks)

`minStake`, `unbondingPeriod`, `maxConcurrentRegistrationsPerStakeUnit`, `modelMinStakeBounds[min,max]`.

### Open decisions

- Per-role min stake (auditor vs aggregator) — recommend **no** for 2.0, single floor.
- Delegation — out of scope until P5+. ✅ Confirmed (Abraham, via Slack, 2026-07-21), not just Umer's recommendation.

---

## 4. Slashing — auditors & aggregators (P3-4.1 / 4.2 / 4.3)

**Goal:** misbehaviour is cheaper to punish than to commit; honest-but-offline is punished less than malicious.

### Slashing conditions taxonomy

| # | Condition | Role | Detection | Tier |
|---|---|---|---|---|
| S1 | Missed audit vote in assigned batch | Auditor | On-chain (already implemented) | Partial |
| S2 | Missed T1/T2 aggregation submission | Aggregator | On-chain (already implemented) | Partial |
| S3 | Score deviation beyond threshold from cross-auditor median (per model, per GI) | Auditor | On-chain comparison at `finalizeEvaluation` — requires median computed on-chain | Partial → Full on repeat |
| S4 | Invalid aggregation: submitted T1/T2 CID whose recomputation from inputs fails verification | Aggregator | Off-chain challenge + on-chain dispute (S4 is the main dispute-resolution consumer) | Full |
| S5 | Repeated liveness failures (≥ `r` partial slashes within `w` GIs from one slasher contract, or ≥ `r_g` within a time window `w_g` across all models; issue No. 193) | Both | On-chain counter | Escalated: `MIN_STAKE` + jail (no blacklist) |
| S6 | Registration without capacity (registers, never participates, across models) | Both | On-chain counter | Partial, escalating |

### Penalty tiers

- **Partial slash:** fixed fraction of `minStake` (e.g., 25–50%), not the flat `minStake()` used today — today's flat amount fully unstakes a floor-staked validator for one missed vote, which over-punishes liveness faults. Make the fraction a DAO parameter.
- **Full slash:** entire slashable stake (active + unbonding) + blacklist. Reserved for provable malice (S4).
- **S5 escalation:** a flat `MIN_STAKE` slash plus a jail of `s5JailDuration` (7 days by default), applied by `DinValidatorStake.slashPartial`. There is no blacklist; once the jail expires the validator can `reactivate()` after topping up to `MIN_STAKE`.
  - ✅ **Resolved (Abraham, issue No. 274, 2026-10-25): keep the code's behaviour.** S5 punishes unreliability, not provable malice, so the irreversible full slash + blacklist stays reserved for S4. One outage can also trigger S5 on a validator serving many models at once (the global-threshold calibration concern on issue No. 155), which makes a permanent ban disproportionate.
  - *Mainnet follow-up:* we may add an escalation path where repeated S5 escalations after a jail lead to a full slash + blacklist.
- **Jailing:** `_syncValidatorStatus` already produces a Jailed state below min stake; keep — jailed validators cannot register until they top up.

### Slashed-stake destination (resolved, P3-4.2)

Options were: (a) burn, (b) treasury, (c) redistribute to honest validators of the same GI, (d) split.
✅ **Resolved (Abraham, via Slack, 2026-07-21): split — 50% burn / 50% treasury.** Burning creates a deflationary sink and avoids perverse incentives (validators profiting from peers being slashed encourages false disputes); the treasury half funds dispute adjudication costs. Do **not** redistribute to the reporting validator beyond a fixed dispute bounty (see below). Today's behaviour (tokens stranded in the stake contract) is an accidental burn — make it explicit either way.

### Dispute resolution (P3-4.3)

- Any staked validator can open a dispute against an S3/S4 outcome within a **dispute window** (e.g., 1 GI or fixed time) by posting a **dispute bond** (forfeited if frivolous, returned + fixed bounty from treasury if upheld).
- Upheld dispute → re-evaluation by a **fresh validator subgroup** (reassignment selector excludes accused + original batch).
- Failure modes to document (P3-DOC3): validator offline mid-evaluation, dispute window expiry, all-validator collusion (out of threat scope > ~50%, per Roadmap §5).

### Invariants (feed P3-6.3b fuzz tests)

- Total staked supply never increases after a slash.
- Slashed amount always reaches its declared destination (burn address / treasury), never a third party.
- A slash can never make `activeStake + pendingWithdrawals` negative or leave a validator Active below min stake.

---

## 5. GI pool — clients, auditors, aggregators

**Goal:** pay eligible validator contributions from the funded per-GI pool. For DevNet 2.0, the pool remains denominated in DIN and is funded by the model-owner fee and protocol issuance; the client share is 0% at launch (#283). After 2.0, fees move to the chain's native currency, while DIN is reserved for staking and issuance (#340).

### Funding: the per-GI pool

For the DevNet 2.0 interim arrangement, each GI's DIN pool is funded from:

1. **Model-owner fee deposit** — the existing `totalDepositedRewards` deposit in `DINTaskAuditor`, made a *precondition of `startGI`* (a GI cannot open unless the pool covers the configured per-GI minimum).
2. **DIN issuance** — the per-GI amount from the emission contract (P3-5.2), decaying on schedule.

The 60/20/15/5 split below is an earlier proposal, not the launch allocation. At launch the client share is 0%; the active split must follow the approved deployment parameters.

| Earlier proposal | Recipient class | Basis |
|---|---|---|
| 60% | Clients | Proportional to BlockFLow marginal-gain score among *accepted* models (score ≤ 0 or rejected ⇒ 0) |
| 20% | Auditors | Equal per completed audit assignment in the GI |
| 15% | Aggregators | Per finalized T1/T2 batch completed |
| 5% | Treasury | Network cut (see Fees §7) |

### Settlement & claims

Settlement is **per-GI** and split into two on-chain steps so that neither is a loop over participants (BL-10 / DD-4 — the earlier "`endGI` computes every entitlement in one transaction" design was `O(clients + auditors + aggregators)` in a single call and exceeded the L2 block gas limit at spec scale):

1. **`endGI` → `settleRewards(gi, aggregatorTotalWeight)`** stores an O(1) per-GI snapshot: the client / auditor / aggregator pool amounts (the bps split of the funded pool) plus the aggregator-weight total. The treasury share is the rounding-dust remainder (`pool − clientPool − auditorPool − aggregatorPool`), absorbing the bps-split dust so the four shares sum to exactly the pool. No per-client, per-auditor, or per-aggregator iteration runs here.
2. **`claimReward(gi)`** — each participant calls this once. It computes only *that caller's* share in O(1): client share from their own `finalMedianScore` over `giTotalApprovedScore`; auditor share from their own `auditorGIWeight` over `giTotalAuditWeight`; aggregator share from their own per-(aggregator, finalized-batch) `aggregatorWeight` over the snapshotted total. It credits `claimable[msg.sender]`.
3. **`claimRewards()`** is unchanged — the pull-payment withdrawal of a caller's accumulated `claimable` balance across all GIs.

- **Incremental totals:** the denominators `claimReward` divides by are accumulated *during* the GI, on loops that already run for other reasons — `giTotalApprovedScore` in `finalizeEvaluation`, `giTotalAuditWeight` / `auditorGIWeight` in `revealAuditScore`, `aggregatorWeight` / `totalAggregatorWeight` in `finalizeT1Aggregation` / `finalizeT2Aggregation`. `settleRewards` therefore needs no scan to derive them.
- **Aggregator weighting:** one weight unit per (aggregator, finalized T1/T2 batch) pair, counted only for aggregators who revealed a submission in that batch — an assigned aggregator who never committed or never revealed earns nothing for it ([issue #309](https://github.com/InfiniteZeroFoundation/DevNet/issues/309)). An aggregator credited for both a T1 batch and the T2 batch earns a proportionally larger share, not a flat per-address amount.
- **What's on-chain vs off-chain:** scores land on-chain (auditor submissions, already implemented); the proportional split is computed on-chain — at claim time, per participant — so payouts are verifiable. Heavy scoring math stays off-chain in the Python services; the chain only sees submitted scores.
- **Unclaimed shares:** claimable indefinitely; no expiry for 2.0. A participant who never calls `claimReward(gi)` simply leaves their share unaccrued in the contract — it is not swept or reassigned. The proportional division (`pool * share / total`) floor-rounds, so up to `participants − 1` wei per role pool per GI is stranded regardless of who claims — accepted as permanent, economically negligible dust rather than fixed, since a sweep would need the kind of per-bucket participant-count tracking the "no scan needed" design above deliberately avoids ([issue #250](https://github.com/InfiniteZeroFoundation/DevNet/issues/250), [DINTaskAuditor.md §13 No. 4](../../Documentation/technical/contracts/DINTaskAuditor.md#13-review-notes--open-caveats)).
- **Anti-gaming:** duplicate-update discounting is inherent in BlockFLow sequential fold-in (P3-SCR verifies); score inflation by a single auditor is bounded by the median; a client scoring ≤ pass-score threshold earns nothing, so spam costs compute for zero return.

### Open decisions

- Exact split percentages (simulate in P3-5.2 at 10–50 validators / 100–500 clients per model).
- Aggregator pool share now scales with the **number of finalized T1/T2 batches** an aggregator completed (per-batch weighting, shipped in BL-10). Whether it should *also* scale with batch size (linear in models aggregated within a batch) is still open — fold into the P3-5.2 simulation alongside the split percentages.
- Denominating pool minimums in DIN vs fiat-oracle terms — plain DIN for the 2.0 interim pool; after 2.0, the fee pool uses the chain's native currency.

---

## 6. Scoring & auditing — client local models (WP 2.2 ✅, P3-SCR)

**Goal:** turn each client's submitted update into (a) an accept/reject decision and (b) a contribution score — without auditors ever seeing raw data. Clients receive no GI pool share at launch.

### Pipeline (per model, per GI)

1. **Pre-filters (cheap, off-chain, per auditor):** norm-bound check (rejects scaling/garbage), basic sanity (shape, dtype, NaN).
2. **BlockFLow-inspired scoring (off-chain, per auditor):** marginal-gain of the update vs current global model on the auditor's held-out audit test set (assigned via `assignAuditTestDataset`); cosine-to-consensus; sequential fold-in with permutation averaging (discounts duplicates).
3. **On-chain submission:** each auditor in the batch submits score + eligibility vote (`setAuditScorenEligibility`) — already implemented.
4. **Consensus:** **median across the auditor batch** is the canonical score (tolerates < 50% dishonest auditors). 2.0 change: compute the median on-chain at `finalizeEvaluation` so it is the slashing reference (S3) and the pool-share basis (§5) — today eligibility voting exists but the canonical per-model score isn't derived on-chain.
5. **Eligibility:** median ≥ `passScore` (`updatePassScore`, exists) ⇒ model enters T1 aggregation; else rejected, zero client share.
6. **Auditor accountability:** |auditor score − median| > deviation threshold ⇒ S3 slash candidate. Threshold must be validated empirically in P3-SCR before slashing on it (avoid punishing honest variance from heterogeneous audit test sets — start with a wide threshold + warning-only "shadow mode" for the first weeks of DevNet 2.0, then tighten).

### Threat coverage (per Roadmap §5)

In scope: crude poisoning (label-flip, sign-flip, scaling, garbage — caught by norm bound + marginal-gain gate), Sybil clients (spam costs compute, earns nothing below pass score), score inflation (median-bounded). Out of scope for 2.0: backdoors (RES-2), >50% auditor collusion.

### Aggregator auditing

T1/T2 outputs are deterministic functions of accepted inputs ⇒ verifiable by recomputation. 2.0 mechanism: any validator may recompute and open an S4 dispute; no proactive re-audit of every batch (cost). Proactive spot-checking can come later.

---

## 7. Tokenomics — DIN token (P3-5.1 / 5.2)

**Goal:** DIN is the validator staking token, with new DIN entering through issuance. DevNet 2.0 temporarily keeps its DIN-denominated GI pool; after 2.0, network fees use the chain's native currency.

### Utility (demand sinks)

1. **Staking** — validators must hold and lock DIN (the primary sink).
2. **Fees** — registration and manifest fees are paid in the chain's native currency today; after 2.0, the per-GI network fee also uses the chain's native currency (see §8). The 2.0 interim GI pool is denominated in DIN.
3. **GI pool deposits** — model owners fund the 2.0 interim pool in DIN; this is not the long-term fee denomination.
4. **Governance** — future DAO weight (P5+, design hook only).

### Supply policy

| Flow | Mechanism | 2.0 design |
|---|---|---|
| **Mint — deposit** | `depositAndMint` ETH→DIN at `dinPerEth` (exists) | ✅ **Resolved:** keep active (faucet mode) for devnet; the deposited ETH backing should route to treasury, not `owner()` withdrawal. **Cap on testnet. Retire on mainnet**, replaced by the fair-launch validator/active-participant distribution recorded in [BL-18](../BACK_LOG.md). No ICO, pre-sale, or VC allocation is in the current plan; eligibility rules and amounts remain unset. |
| **Mint — emission** | None today | New emission contract (P3-5.2): per-GI DIN issuance, ✅ **geometric decay per epoch confirmed**, inflation guard (per-GI mint ceiling) tied to GI lifecycle events only. `MAX_SUPPLY`: ✅ **resolved as deliberately open/dynamic for now** — no hard cap at freeze time, supply governed by issuance vs. burn, hard cap possible later via governance once economics are proven. |
| **Burn — slashing** | Accidental (stranded in stake contract) | Explicit: slashed-stake burn share (§4). |
| **Burn — fees** | None | ✅ **Resolved:** burn a fraction of *both* on-chain protocol fees and validator network fees (dual sources, P3-5.3), start at 0%, keep the hook. Reserve a public-goods routing slot alongside `{validatorPool, treasury, burn, storage}` now even though it stays unfunded initially. |
| **Treasury** | None (owner-withdraw patterns) | Dedicated treasury address/contract receiving: network fee split, slashed-stake share, deposit backing. DAO-controlled spend (multisig path per Roadmap §1). |

### Modelling requirement (P3-5.2, before contracts)

Simulate: does the pool + emission produce stable validator income at target / 10× / 0.1× participation? Wrong answers here are expensive post-audit — design time is scheduled ahead of contract code, keep it that way.

---

## 8. Fee mechanism — model owners & network treasury (P3-5.3)

**Goal:** model owners pay for the network services they consume; a slice of every flow sustains the treasury.

### Fee lines

| Fee | Payer | When | Exists today? | Denomination (resolved) | Routing |
|---|---|---|---|---|---|
| **Model registration fee** (open-source vs proprietary tiers) | Model owner | `requestModelRegistration` | ✅ (ETH, in `DINModelRegistry`, owner-withdrawable) | Chain's native currency (ETH on Optimism) | → treasury (change from `withdrawFees(owner)`) |
| **Manifest update fee** | Model owner | `requestManifestUpdate` | ✅ (ETH) | Chain's native currency (ETH on Optimism) | → treasury |
| **Per-GI service fee** | Model owner | Precondition of `startGI` | DevNet 2.0 interim: DIN-denominated GI pool deposit (§5); after 2.0: fee in the chain's native currency | Native currency on Optimism is ETH; wrapped form is acceptable if the CLI handles it | Pays validators who did the work |
| **Storage cost line item** | Model owner | Per-GI, alongside service fee | ❌ | Validator network fee → ETH, same reasoning as service fee | Design the routing slot now, keep at 0 until Filecoin migration (RES-1) |
| **Dispute bond** | Disputing validator | Dispute open | ❌ | Slashing-pattern deposit → **DIN** (not a network fee — see [`slashing-taxonomy.md`](slashing-taxonomy.md), §9 item 7) | Returned + bounty if upheld; 50/50 burn/treasury split if frivolous |

### Routing contract (P3-5.3)

Single fee-router with DAO-settable split fractions: `modelOwner → {validatorPool, treasury, burn, storage}` with fractions summing to 100%. All splits are basis-point parameters behind governance hooks (P3-5.1); nothing hard-coded except sane bounds (e.g., treasury cut ≤ 20%).

### Denomination decision

> **Superseded historical decision (Abraham, via Slack, 2026-07-21).** The following split is retained for context; it was superseded by the later decision in issue #340.

- **On-chain protocol fees** (registration, manifest updates, staking, GI pool deposits) → **DIN** — single-asset accounting, reinforces token utility, and `depositAndMint` makes acquisition trivial on devnet.
- **Validator network fees** (model owner → validator, i.e. the per-GI service fee, storage line item) → **stay in ETH** — model owners already pay gas in ETH; requiring them to also hold DIN just to pay validators adds friction the on-ramp doesn't fully remove. Mirrors how Ethereum uses ETH for gas without forcing a separate token for network usage. The dispute bond is *not* in this list — it's the challenger's own slashing-pattern stake (item 1's DIN resolution), not a payment to a validator for a service; see item 7.

Migration: add DIN-denominated params for the protocol-fee lines only, deprecate their ETH variants after one release. The fee router must still handle both assets (DIN for protocol fees, ETH for network fees). **This plan is superseded; do not use it as the current denomination decision.**

**Current decision (#340):** DevNet 2.0 keeps the existing DIN-denominated GI pool, including model-owner deposits and per-GI emission, with the client share at 0% (#283). After 2.0, model owners pay per-GI fees in the chain's native currency; DIN is for validator staking and issuance, and dispute bonds remain in DIN. The post-2.0 fee pool is separate from the validator-only DIN issuance pool.

### Dynamic fees

Admin/DAO-settable base rate + per-role multipliers (P3-5.3). No algorithmic (demand-based) fee logic in 2.0 — parameterize now, automate later.

---

## 9. Consolidated open-decision list

Decisions that must be made (with owner + roadmap slot) before DevNet 2.0 contracts freeze. Items 1, 5, 8–11 are **resolved** (Abraham, CEO/white-paper author, via Slack, 2026-07-21) pending the discussion threads being updated to reflect it — see [`p3-design-plan.md`](p3-design-plan.md). The fee denomination in item 4 was superseded by the later decision in #340.

1. **Slashed-stake destination** — ✅ **Resolved: 50% burn / 50% treasury.** Burn is a deflationary sink; treasury funds dispute adjudication. Reporters get a fixed bounty only, never a share of the slash. Owner: Umer, P3-4.2.
2. **Partial-slash fraction & S3 deviation threshold** — still open, needs P3-SCR empirical data; shadow-mode first. Abraham's reply layered an Ethereum-style penalty *framework* on top of this (not yet a fraction/threshold number): a correlation penalty scaling with how many validators are slashed in a short window, ejection to a draining withdrawal queue, and an inactivity leak for persistent offline validators. Owner: Umer, P3-4.1 + P3-SCR.
3. **GI pool split percentages** — follow the approved launch parameters; clients receive 0% at launch (#283).
4. **Fee denomination** — ✅ **Resolved in #340:** DevNet 2.0's interim GI pool remains DIN-denominated; after 2.0, per-GI fees use the chain's native currency, while DIN is reserved for validator staking and issuance. See the current decision in §8. Owner: Umer, P3-5.3.
5. **Emission schedule shape + MAX_SUPPLY** — ✅ **Partially resolved.** Geometric decay per epoch and a GI-lifecycle-tied inflation guard are confirmed. `MAX_SUPPLY` is deliberately left **open/dynamic for now** — no hard cap at freeze time; supply is governed by issuance vs. burn, with a hard cap possible later via governance once the economics are proven. Decay rate/epoch length numbers and the simulation bar (stable validator income at target / 10× / 0.1× participation) are unchanged from §7. Owner: Umer (design), Robbert (contract).
6. **Per-model stake requirement bounds** — P3-5.1. Owner: Umer.
7. **Dispute bond size & window length** — ✅ **Denomination resolved: DIN** (slashing-pattern security deposit, not a §8 validator network fee — see [`slashing-taxonomy.md`](slashing-taxonomy.md)). Size & window length still open — P3-4.3. Owner: Umer (design), Robbert (contract).
8. **`depositAndMint` cap/retirement plan for testnet** — ✅ **Resolved.** Keep active (faucet mode) on DevNet; cap on testnet; retire on mainnet, replaced by the fair-launch validator/active-participant distribution recorded in [BL-18](../BACK_LOG.md). No ICO, pre-sale, or VC allocation is in the current plan; eligibility rules and amounts remain unset. Owner: Umer.
9. **Burn policy** — ✅ **Resolved.** Burn from both on-chain protocol fees *and* validator network fees (dual sources), plus the existing slashed-stake burn share (item 1). Reserve the public-goods routing slot in the fee router now (`{validatorPool, treasury, burn, storage, publicGoods}`) even though it stays unfunded initially — see §8. Owner: Umer, P3-5.3.
10. **White paper §46 scope items** — ✅ **Resolved.** DPoS delegation stays parked to P5+ (confirms existing default, §3). Encrypted test dataset (paper §5.2.3b) — adopt in 2.0. Test-set resampling (paper §5.2) — adopt in 2.0. Commit-then-reveal between auditors (paper §5.2) — in scope for P3 (§6 scoring hardening). Non-coin-based voting credits (DPPs) — din-dao itself is deferred to post-mainnet (2026-08-04, see [DESIGN_DECISIONS.md DD-1/DD-2](DESIGN_DECISIONS.md#dd-2--dao-voting-power-model-coin-weighted-vs-quadratic-vs-non-coin-based)), so the stance-documentation ask carries over to whenever that design work resumes; P3 still ships `onlyOwner` governance only. Owner: Umer, P3-SCR / P3-DOC7.
11. **White paper §8.1 delegator/removal semantics** — ✅ **Resolved for 2.0:** jail/blacklist, not permanent removal (§4 jailing). Full §8.1 alignment (delegator penalties, forced re-registration) is deferred until delegation lands (item 10 / §3 open decisions).
12. **Slashing-framework translation** — flagged, not resolved: Abraham's Ethereum-DPoS framing (double-signing, surrounding votes, 1/32 immediate penalty) is consensus-validator language that doesn't map directly onto DIN's liveness/correctness conditions (S1–S6 above). Needs a translation pass before it's a drop-in spec for item 2, not just a restatement of Ethereum's numbers.
13. **`dinPerEth` rate-setting authority** — not resolved, and not previously tracked as a numbered decision here: today it's a bare `owner()`-settable admin parameter with no formula, peg target, or DAO gate ([issues/tokenomics.md](../issues/tokenomics.md) Gap 1). §9-8 resolves the faucet's *lifecycle* (active → capped → retired) but not who sets the rate or by what rule while it's active on DevNet/testnet. Owner: Umer.
14. **ICO vs. validator distribution** — ✅ **Resolved in favor of the fair-launch validator/active-participant path.** [BL-18](../BACK_LOG.md) records Abraham’s Jul 31, 2026 decision: no ICO, pre-sale, or VC allocation. Eligibility rules and amounts remain unset; [issue #75](https://github.com/InfiniteZeroFoundation/DevNet/issues/75) tracks the distribution work. This does not guarantee testnet participants an allocation or resolve `MAX_SUPPLY` (item 5).

---

## 10. Cross-references

- [`p3-design-plan.md`](p3-design-plan.md) — coordination page for the P3 design push: mechanism → GitHub issue map, discussion links for the §9 open decisions.
- [`tokenomics-design.md`](tokenomics-design.md) and [`staking-design.md`](staking-design.md) — easy-to-follow entry points for §7 (tokenomics) and §3 (staking); current implemented staking state is documented in `Documentation/technical/mechanisms/staking-mechanism.md`.
- [`whitepaper-summary.md`](whitepaper-summary.md) — white paper summary + gap/alignment checklist; §8 items feed the designs above.
- `Developer/ROADMAP.md` — WP scheduling (P3-4.x, P3-5.x, P3-SCR, P3-6.x, P3-DOC2/3/5).
- `Documentation/public/workflows/din-workflow.md`, `Documentation/public/workflows/model-workflow.md` — current GI lifecycle these mechanisms attach to.
- `foundry/src/DinValidatorStake.sol`, `DINTaskCoordinator.sol`, `DINTaskAuditor.sol`, `DINModelRegistry.sol`, `DinCoordinator.sol`, `DinToken.sol` — current implementations referenced in §2.
- Roadmap Discussion §2 (BlockFLow over Shapley), §3 (Filebase→Filecoin fee hook), §5 (threat model scope).
- PR #13 upgradeable proxy layer — all new mechanism contracts should follow its Transparent Proxy + `_disableInitializers()` + `__gap` conventions from day one.
