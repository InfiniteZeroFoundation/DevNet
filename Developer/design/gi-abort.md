# GI abort: recovering a stalled Global Iteration (issue #222, BL-30)

**Status:** proposal for review. Nothing here is implemented. Per the P3 rule, contract work starts only once this design is agreed and recorded in [MECHANISM_DESIGN.md](MECHANISM_DESIGN.md).

**Decided policy (Abraham, [#222](https://github.com/InfiniteZeroFoundation/DevNet/issues/222), 2026-10-26):** anyone may abort once a GI has been stalled past a timeout, with no early abort; locked rewards go back to whoever funded them; the GI's registration slots are released; participants who failed to reveal are still penalised under the existing rules, and honest participants are not; engineers propose the timeout value. This note turns that policy into a contract design and sizes it.

**Pools after DevNet 2.0 (Abraham, [#340](https://github.com/InfiniteZeroFoundation/DevNet/issues/340), 2026-11-29):** for 2.0 the GI pool stays in DIN, emission included, as the code is today. After 2.0 the GI pool is a fee pool in the host chain's native currency (or its wrapped form), never DIN, and `DinEmission` pays into a separate, validator-only DIN pool until time-based issuance replaces it. This design follows that rule; anything below that relies on DIN in the fee pool is marked **2.0-only**.

## 1. The problem

`finalizeT1Aggregation` / `finalizeT2Aggregation` revert the whole call when any one batch has no winning CID or fewer than 2 of 3 reveals ([`DINTaskCoordinator.sol`](../../foundry/src/DINTaskCoordinator.sol)). `endGI` needs `AggregatorsSlashed`, and `startGI` needs `GenesisModelCreated` or `GIended`. Nothing can skip a batch or end the GI early. So two aggregators who never reveal stop the model for good, and its reward pool and the validators' registration slots stay locked. The same happens if the model owner simply stops calling the phase functions, since almost every transition is `onlyOwner`.

The task contracts are not upgradeable. An abort path only helps models deployed after it lands, so it has to be in before the DevNet 2.0 deploy ([#284](https://github.com/InfiniteZeroFoundation/DevNet/issues/284)).

## 2. Proposed design

### 2.1 Stall detection

- Add `uint64 giStateChangedAt` to `DINTaskCoordinator` and set it in the existing `_setGIstate` (one extra SSTORE per transition, and `_setGIstate` is already the single place every transition goes through).
- A GI counts as **stalled** when `block.timestamp >= giStateChangedAt + giAbortTimeout` and the state is between `GIstarted` and `AggregatorsSlashed` inclusive (ordinals 5–27). The setup states (`AwaitingDINTaskAuditorToBeSet` to `GenesisModelCreated`, ordinals 0–4) are never eligible, however long they sit, so `abortGI(0)` always reverts and can't move the coordinator past the `AwaitingGenesisModel` state that `setGenesisModelIpfsHash` requires. GI 0 only ever sits in those setup states, so this keeps it out of the abort path. `GIended` and `GIaborted` are terminal and not eligible either.
- The timer measures time since the last transition, not since `startGI`. A GI that is still making progress can't be aborted however long it runs, and one that stops anywhere, whether it's owner-driven or a missing reveal quorum, becomes abortable after the timeout.

### 2.2 `abortGI(gi)`: permissionless

- `abortGI(uint gi)`: `onlyCurrentGI(gi)`, reverts `TC_GINotStalled` unless stalled, then `_setGIstate(GIaborted)` and calls `dinTaskAuditorContract.onGIAborted(gi)`.
- **New terminal state `GIaborted`, appended after `GIended` (ordinal 29).** Appending, unlike the earlier mid-enum insertions, keeps every existing ordinal stable for `dincli/cli/utils.py`'s mirrors and the subgraph's `GIStateChanged` mapping.
- `_startGI` accepts `GIaborted` as well as `GenesisModelCreated` / `GIended`, so the model can run GI + 1 straight after an abort.

**Which model the next GI trains on.** The next GI starts from the global model of the **last GI that reached `GIended`**, or from the genesis model if no GI has ended yet. An aborted GI never contributes a model, even if its T2 batch was already finalized. Today `client train` reads T2 batch 0 of exactly `current_GI - 1` ([`client.py`](../../dincli/cli/client.py)), which breaks both ways after an abort: an early abort can leave no T2 batch, so `getTier2Batch` indexes an empty array and reverts; a late abort (from `T2AggregationDone`, `AuditorsSlashed` or `AggregatorsSlashed`) leaves a finalized CID from a GI that was never completed.

- On-chain, the marker is the auditor's `giAborted[gi]` (§2.3), so no abort flag is added to the coordinator. Every GI below the current one ended either `GIended` or `GIaborted`, because `_startGI` accepts nothing else.
- In `dincli`, one shared helper resolves the base model: walk `g` down from `current_GI - 1`, skip every `g` with `giAborted[g]`, and use T2 batch 0's `finalCID` from the latest non-aborted GI that has a nonzero CID. Check that the T2 batch exists before calling `getTier2Batch`; today that getter indexes the array and reverts when no T2 batch was created. Add a non-reverting batch-count/presence view for this check. Skip GIs with no batch or a zero CID; if no usable batch is found, use `genesisModelIpfsHash`.
- The local cache file is named after the GI the model came from (`gm_{base_gi}.pt`), not `gm_{current_GI-1}.pt`. `dincli` downloads the resolved CID to that path and passes the path to the training service. Both bundled services ([`cache_model_0/services/client.py`](../../cache_model_0/services/client.py) and [`cache_model_1/services/client.py`](../../cache_model_1/services/client.py)) must load that supplied path instead of reconstructing `gm_{gi-1}.pt`.

### 2.3 Rewards: refunded to their funders (pull)

`depositRewards` is open to anyone and today records only the pooled `giRewardPool[gi]`. Refunding to funders needs per-funder attribution:

- `DINTaskAuditor.depositRewards` additionally records `rewardDeposits[gi][msg.sender] += amount` and `giTotalDeposits[gi] += amount` (two extra SSTOREs per deposit; deposits are rare). It also reverts for an aborted GI, since `gi >= GI()` alone would still accept deposits into the current, aborted one.
- `onGIAborted(gi, …)` (`onlyTaskCoordinator`) sets `giAborted[gi] = true` and snapshots the pool that is left: `abortRefundPool[gi] = giRewardPool[gi]`. It doesn't loop over funders or registrants (the auditor slash pass in §2.5 is the only loop, and it's the existing one).
- `refundAbortedRewards(gi)`: the caller withdraws `rewardDeposits[gi][msg.sender] * abortRefundPool[gi] / giTotalDeposits[gi]`, and their deposit is then zeroed. This is a pull, like `claimReward`, so it stays O(1).
- An aborted GI never reaches `settleRewards`, so `claimReward` already reverts for it (`TA_RewardsNotSettled`), and nobody else can claim the pool.

**Upheld disputes before the abort: every funder bears the penalty pro rata.** An upheld test-data dispute already takes `disputePenaltyBps` out of `giRewardPool[gi]` and burns/forwards it (`_upholdTestDataDispute`), so after one, the recorded deposits add up to more than the pool holds. Without a rule, the first funders to withdraw would get their full deposit and the last would find the pool short. So each funder gets back their share of the snapshotted pool, `deposit × abortRefundPool / giTotalDeposits`:

- This matches a GI that ends normally. There the penalty reduces the pool before `settleRewards` splits it, so it reduces the rewards paid out of every funder's money in proportion.
- Order can't change any entitlement. Both the numerator and the denominator are fixed at abort: deposits into an aborted GI revert, and no dispute penalty can be charged after the abort (§4). Each refund depends only on the caller's own deposit. Floor rounding leaves at most one wei per funder in the auditor.
- With no upheld dispute, `abortRefundPool == giTotalDeposits` and every funder gets exactly what they deposited.
- Charging the penalty to the model owner's deposit first was considered and rejected. `depositRewards` is open to anyone, the owner may fund from a different address, and ownership can change, so the owner's deposit can't be identified reliably on-chain. It would also need a second rule for a penalty larger than the owner's deposit.
- Emission's deposit bears its share too. `reclaimAborted` burns what it gets back, which is the deposit less its share of the penalty, and that share was already burned or forwarded by `_burnAndForward`.

**The refund is in whatever token the pool holds.** For 2.0 that is DIN (**2.0-only**). After 2.0 the fee pool holds the deployment's fee token (the native currency's wrapped form, e.g. WETH on Optimism), so `refundAbortedRewards` returns that token, and the funder is the model owner (or whoever else paid the fee). The mechanism is the same; only the token address changes, which is why the refund reads the pool's token rather than assuming DIN.

**Emission-funded amounts are burned (decided in review).** That DIN was minted for a GI that never completed, so nobody earned it, and burning undoes the mint. It also fits #340, where new DIN only reaches validators through measured contribution. Returning it to the schedule is ruled out because it would let the emission be re-used.

- **2.0 (DIN pool, 2.0-only):** `DinEmission.fundGI` is the `msg.sender` of its deposits, so its refund belongs to the emission contract. Add a permissionless `DinEmission.reclaimAborted(taskAuditor, gi)` that calls `refundAbortedRewards(gi)` and burns the DIN it receives (`DinToken.burn` burns the caller's own balance, so no new token permission is needed). `DinEmission` has about 20 KB of headroom, so this costs nothing that matters.
- **After 2.0 (validator-only DIN pool):** emission no longer goes into the fee pool, so `reclaimAborted` is reworked to reclaim the aborted GI's share of the separate validator-only pool and burn it. The fee-pool refund above then never involves DIN. This is designed together with that pool in [#340](https://github.com/InfiniteZeroFoundation/DevNet/issues/340) package B; once time-based issuance (package C) replaces per-GI emission, there is no per-GI emission left to reclaim.

**Open question for #340 B: owner-caused stalls under fees.** A full refund to the funder is fine for the 2.0 DIN pool. Once the pool is a network fee, a model owner who stalls a GI after validators have already done work (e.g. stops calling the phase functions after evaluation) would get the whole fee back while those validators get nothing. Whether part of the fee should go to validators who did work before the stall is left to #340 B rather than solved here.

### 2.4 Registration slots

`releaseGIRegistrationSlots(gi)` already does the work, bounded by `MAX_REGISTERED_AGGREGATORS` / `MAX_REGISTERED_AUDITORS` and guarded against a second call. Two changes:

- Treat `GIaborted` like `GIended` in its ended-GI check.
- **Drop `onlyOwner`.** The function is idempotent and only valid for an ended GI, so making it permissionless is safe, and the abort path then never depends on the owner. It also removes bytecode.

`abortGI` itself does not loop over registrants.

### 2.5 Penalties: only the faults the stall reveals

Validators can only cause a stall in the T1/T2 reveal phases. Evaluation tolerates non-votes, and every other transition is owner-driven. So:

The rule is that every fault already on record when the GI aborts is penalised **once**, under the existing rules, and nothing else is. A missed reveal is on record once its reveal window has opened. The stall itself is never a fault: only an owner can cause a stall outside the reveal phases, so an owner-caused stall slashes nobody for the stall. The owner pays through the delay and the lost GI, and gets their deposit back less any dispute penalty, so stalling on purpose gains nothing. Validators can only cause a stall in the T1/T2 reveal phases, because evaluation tolerates non-votes.

**Aggregators.** `abortGI` runs an aggregator pass only if the regular one hasn't run yet, i.e. the state before the abort is below `AggregatorsSlashed`. The pass reuses `_slashBatch`, the per-batch body that `slashAggregators` already shares between T1 and T2, and goes tier by tier:

| Tier's position at abort | What the abort pass does for that tier |
|---|---|
| Finalized (T1 from `T1AggregationDone`, T2 from `T2AggregationDone`) | The full existing rule: S2 (`AGG_T*_NO_SUBMISSION`, `s2SlashFractionBps`) for every assigned aggregator who didn't reveal, and `BAD_CONSENSUS` for a revealer whose CID differs from `finalCID`. |
| In reveal and unfinalized (`T1AggregationRevealStarted` / `T2AggregationRevealStarted`), i.e. the tier that stalled | S2 only for aggregators who didn't reveal. No `BAD_CONSENSUS`, since no consensus was reached. The abort pass must add an explicit `finalCID == 0` guard before applying `BAD_CONSENSUS`; current `_slashBatch` does not provide this guard, and the new check protects honest revealers in an unfinalized tier. |
| Still in commit (`T1AggregationStarted` / `T2AggregationStarted`) or not reached | Nothing. Reveal never opened, so nobody has missed one. |

So the two-of-three case is covered: if T1 finalized with 2 of 3 reveals and T2 then stalls in reveal, the T1 non-revealer gets S2 from the T1 pass and the T2 non-revealers get S2 from the T2 pass. Each penalty is applied once. A GI aborted from `AggregatorsSlashed` has already had the regular pass, so the abort adds no aggregator slash, and an aborted GI can't be aborted or slashed again. The slashes feed the per-slasher and global S5 rings as usual.

**Auditors (decided in review).** `abortGI` runs the existing auditor pass (S1 for non-revealers, and S3 where it's enabled) only if the state before the abort is from `LMSevaluationClosed` up to, but not including, `AuditorsSlashed`. By `LMSevaluationClosed` the evaluation is final (`finalizeEvaluation` has set each median), so the pass applies unchanged. From `AuditorsSlashed` onward the regular pass has already run, so running it again would penalise the same auditors twice and double-count them in S5; the abort skips it. Before `LMSevaluationClosed` evaluation never closed, so nobody's vote can be judged missing yet and no auditor is slashed.

Implementation: move the body of `DINTaskAuditor.slashAuditors` into an internal helper that both `slashAuditors` and `onGIAborted` call. `abortGI` reads the state before setting `GIaborted` and passes `slashAuditors = (state >= LMSevaluationClosed && state < AuditorsSlashed)` to `onGIAborted`. The loop and the slash logic are already in the auditor (2,286 B margin, §3), so the coordinator adds two comparisons and an argument. The aggregator side calls the same tier loop as `slashAggregators`, with per-tier conditions.

### 2.6 Timeout value

Testnet default (agreed in review): **`giAbortTimeout` = 3 days**. It's an owner-settable parameter with a hard cap (`MAX_GI_ABORT_TIMEOUT` = 30 days), so the owner can't set it so high that abort is effectively disabled, and a floor (1 day) so it can't be used for an early abort. 3 days is well above any phase window used on DevNet today and short enough that validators' slots and funders' DIN aren't locked for long. The final value goes into [#155](https://github.com/InfiniteZeroFoundation/DevNet/issues/155) with the other testnet parameters.

## 3. Contract size: this needs room made first

| Contract | `develop` 198a9b7 (Nov 29, via_ir, CI size gate) | Margin under EIP-170 | Above the 1,024 B fail line |
|---|---|---|---|
| `DINTaskCoordinator` | 23,534 B | 1,042 B | 18 B |
| `DINTaskAuditor` | 22,290 B | 2,286 B | 1,262 B |

The coordinator is already in the gate's warn band and only 18 B above its fail line, so it has effectively no room for anything new. Rough cost on the coordinator: `giStateChangedAt` and its write, `abortGI`, the timeout setter with bounds, three new errors, the `_startGI` and `releaseGIRegistrationSlots` condition changes, the abort-time aggregator pass with its per-tier conditions, the `finalCID == 0` check in `_slashBatch`, the non-reverting T2 batch-count view for client model resolution, and the auditor-slash flag come to an **estimated 500–800 B**, well past the fail line. The auditor side (`rewardDeposits`, `giTotalDeposits`, the refund snapshot, `onGIAborted` with the shared slash helper, `refundAbortedRewards`, and the aborted-GI checks in `depositRewards` and the dispute paths) is roughly 400–550 B, which fits.

**Sequencing:** the T1/T2 dedup on `DINTaskCoordinator` ([#201](https://github.com/InfiniteZeroFoundation/DevNet/issues/201) Part A) has to land first, then the abort. The biggest candidate is deduplicating the T1/T2 paths: `commitT*`, `revealT*` and `finalizeT*Aggregation` are near-identical per tier. One tier-parameterised internal each (the `TierKind` enum already exists for the commit hash) should save well over 1 KB. That also leaves room for [#194](https://github.com/InfiniteZeroFoundation/DevNet/issues/194) and the #201 Part B slash reason, which add coordinator code too.

## 4. What this design leaves out

- **Skipping a single stuck batch and continuing the GI.** This was rejected as the default. T2 combines every T1 result, so continuing without one batch changes the model, and it needs its own rules for rewards and disputes. A full abort is simpler and matches the decided policy.
- **Who pays gas for an abort.** Nobody is reimbursed. Funders and blocked validators have the incentive to call it themselves.
- **Disputes open at abort time.** Bonds of disputes still active when the GI aborts are returned to the challengers. Nobody adjudicates, and since the challenger isn't at fault, the bond shouldn't be forfeited. No dispute penalty is charged to the pool after the abort either, including through dispute expiry, so the refund snapshot in §2.3 stays final. This needs a check in the dispute paths during implementation.

## 5. Review answers (Abraham, PR #337, 2026-11-29)

1. Timeout: yes, 3 days default, owner-settable between 1 and 30 days (§2.6).
2. Emission refund: burn, not treasury (§2.3).
3. Auditors: non-revealers get S1 on abort once the GI has passed `LMSevaluationClosed` (§2.5). The slash logic sits in the auditor, which has room, so this isn't a size gap.
4. Size first: yes. The T1/T2 dedup ([#201](https://github.com/InfiniteZeroFoundation/DevNet/issues/201) Part A) lands before the abort PR (§3).

Added after review: the refund returns whatever token the pool holds, with the DIN pool and the emission refund marked 2.0-only and `reclaimAborted` to be reworked for the validator-only pool (§2.3); owner-caused stalls under fees are an open question for #340 B (§2.3).

Changes after Santiago's review (PR #337, 2026-11-30):

1. Refunds after an upheld dispute are pro rata from a pool snapshotted at abort, so withdrawal order can't change any entitlement (§2.3).
2. The abort-time auditor pass runs only from `LMSevaluationClosed` up to, but not including, `AuditorsSlashed`, so it never repeats the regular pass (§2.5).
3. The next GI trains on the last `GIended` GI's model, with genesis as the fallback (§2.2).
4. Only `GIstarted` through `AggregatorsSlashed` are abortable, so setup states and GI 0 never are (§2.1).
5. The aggregator abort pass covers missed reveals in finalized tiers as well as in the stalled reveal tier, once each (§2.5).
6. `DinEmission.reclaimAborted` burns the full emission deposit when there was no upheld dispute, and only its pro-rata share of the remaining pool after an upheld dispute; the dispute penalty's existing burn/forward is accounted for separately (§2.3).
7. The late-abort S5 checks distinguish `AuditorsSlashed` (auditor penalties are already counted, but outstanding aggregator penalties are applied once) from `AggregatorsSlashed` (both passes are complete and abort adds no penalties) (§2.5).
8. Both bundled training services load the resolved model path supplied by `dincli`; the client checks batch presence before reading T2 batch 0, and falls back to genesis for an absent batch or zero CID (§2.2).
9. The unfinalized-tier `finalCID == 0` guard before `BAD_CONSENSUS` is a required new check, not behavior already present in `_slashBatch` (§2.5).

## Verification plan (for the implementation PR)

- Unit tests:
  - abort reverts before the timeout and succeeds after it, from each stallable state (`GIstarted` through `AggregatorsSlashed`)
  - setup states (`AwaitingDINTaskAuditorToBeSet` through `GenesisModelCreated`) stay ineligible after the timeout, and `abortGI(0)` reverts
  - no early abort right after a transition
  - `startGI(gi + 1)` works after an abort
  - with no upheld dispute, each funder gets back exactly what they deposited, and a second refund reverts
  - an upheld test-data dispute followed by an abort, with two funders (the model owner and `DinEmission`): each refund is `deposit × abortRefundPool / giTotalDeposits`, the refunds add up to no more than the auditor's balance for the GI, and both withdrawal orders give each funder the same amount
  - `depositRewards` into an aborted GI reverts, and a dispute resolved or expired after the abort returns the bond and charges no penalty
  - with no upheld dispute, `DinEmission.reclaimAborted` burns the full emission deposit (total supply drops by that amount, treasury unchanged)
  - after an upheld dispute, `DinEmission.reclaimAborted` burns only the emission funder's pro-rata share of the remaining snapshotted pool; separately verify the dispute penalty's existing burn/forward and the refund burn
  - `claimReward` reverts for the aborted GI
  - slots are released by a non-owner
  - stalled-tier non-revealers are S2-slashed and revealers are not, with no `BAD_CONSENSUS` in the stalled tier
  - T1 finalized with 2 of 3 reveals, then T2 stalls in reveal: the T1 non-revealer and the T2 non-revealers each get exactly one S2
  - aborting from `T2AggregationDone` applies the full regular rule to both tiers; aborting from `AggregatorsSlashed` adds no aggregator slash
  - aborting from `LMSevaluationClosed` up to `T2AggregationDone` S1-slashes auditors who didn't reveal and not those who did; aborting before it slashes no auditor
  - aborting from `AuditorsSlashed` leaves prior auditor penalties and their S5 entries unchanged, while applying each outstanding aggregator penalty once and recording only those new S5 entries
  - aborting from `AggregatorsSlashed` adds no auditor or aggregator penalties and leaves both S5 counts unchanged
  - S5 rings count the abort slashes
- Add an adversarial scenario to `P3Adversarial.t.sol`: 2 of 3 T1 aggregators withhold reveals, the GI aborts after the timeout, the next GI runs.
- `dincli` base-model selection (mocked chain): after an early abort (no T2 batch), a late abort (finalized T2 CID present) and two consecutive aborts, the CID used for training is the latest usable model from a non-aborted `GIended` GI, and genesis when none is available; verify the batch-presence check avoids the empty-array revert and handles a zero CID.
- Both `cache_model_0/services/client.py` and `cache_model_1/services/client.py` load the resolved `gm_{base_gi}.pt` supplied by `dincli`, including after consecutive aborts; assert the actual file loaded, not only the selected CID.
- Contract size gate in CI, and `dincli`: a `model-owner gi abort` (or any-role) command plus the `GIaborted` state in `dincli/cli/utils.py`.
