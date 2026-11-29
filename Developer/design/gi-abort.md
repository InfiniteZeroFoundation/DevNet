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
- A GI counts as **stalled** when `block.timestamp >= giStateChangedAt + giAbortTimeout` and the state is neither `GenesisModelCreated`, `GIended` nor `GIaborted`.
- The timer measures time since the last transition, not since `startGI`. A GI that is still making progress can't be aborted however long it runs, and one that stops anywhere, whether it's owner-driven or a missing reveal quorum, becomes abortable after the timeout.

### 2.2 `abortGI(gi)`: permissionless

- `abortGI(uint gi)`: `onlyCurrentGI(gi)`, reverts `TC_GINotStalled` unless stalled, then `_setGIstate(GIaborted)` and calls `dinTaskAuditorContract.onGIAborted(gi)`.
- **New terminal state `GIaborted`, appended after `GIended` (ordinal 29).** Appending, unlike the earlier mid-enum insertions, keeps every existing ordinal stable for `dincli/cli/utils.py`'s mirrors and the subgraph's `GIStateChanged` mapping.
- `_startGI` accepts `GIaborted` as well as `GenesisModelCreated` / `GIended`, so the model can run GI + 1 straight after an abort. The genesis/global model carries over unchanged, since the aborted GI never produced a new one.

### 2.3 Rewards: refunded to their funders (pull)

`depositRewards` is open to anyone and today records only the pooled `giRewardPool[gi]`. Refunding to funders needs per-funder attribution:

- `DINTaskAuditor.depositRewards` additionally records `rewardDeposits[gi][msg.sender] += amount` (one extra SSTORE per deposit; deposits are rare).
- `onGIAborted(gi, …)` (`onlyTaskCoordinator`) sets `giAborted[gi] = true`. It doesn't loop over funders or registrants (the auditor slash pass in §2.5 is the only loop, and it's the existing one).
- `refundAbortedRewards(gi)`: the caller withdraws their own `rewardDeposits[gi][msg.sender]`, which is then zeroed. This is a pull, like `claimReward`, so it stays O(1).
- An aborted GI never reaches `settleRewards`, so `claimReward` already reverts for it (`TA_RewardsNotSettled`), and nobody else can claim the pool.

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

- **Stalled in `T1AggregationRevealStarted` / `T2AggregationRevealStarted`:** `abortGI` applies the existing S2 liveness slash (`AGG_T1_NO_SUBMISSION` / `AGG_T2_NO_SUBMISSION`, `s2SlashFractionBps`) to every assigned aggregator in that tier's batches who did not reveal. It reuses the per-batch S2 loop already in `slashAggregators`, factored into an internal helper that both call. These slashes feed the per-slasher and global S5 rings as usual. There's no `BAD_CONSENSUS` slash, because no consensus was ever reached.
- **Stalled anywhere else:** no slashing. The stall is the owner's inaction, and nobody else is at fault. The owner pays through the delay and the lost GI, and their deposit comes back to them, so there is no gain in stalling on purpose.
- **Auditors (decided in review): if the GI had reached `LMSevaluationClosed` before it stalled, auditors who didn't reveal get S1 on abort.** The policy says non-revealers are penalised, and by `LMSevaluationClosed` the evaluation is final (`finalizeEvaluation` has set each median), so the existing auditor slash pass applies unchanged. Implementation: move the body of `DINTaskAuditor.slashAuditors` into an internal helper that both `slashAuditors` and `onGIAborted` call; `abortGI` reads the state before setting `GIaborted` and passes `slashAuditors = (state >= LMSevaluationClosed)` to `onGIAborted`. The loop and the slash logic are already in the auditor (2,286 B margin, §3), so the coordinator only adds one comparison and an argument. Reusing the whole pass also applies S3 where it's enabled, which is the existing rule. A GI that stalls before `LMSevaluationClosed` runs no auditor slashing: evaluation never closed, so nobody's vote can be judged missing yet.

### 2.6 Timeout value

Testnet default (agreed in review): **`giAbortTimeout` = 3 days**. It's an owner-settable parameter with a hard cap (`MAX_GI_ABORT_TIMEOUT` = 30 days), so the owner can't set it so high that abort is effectively disabled, and a floor (1 day) so it can't be used for an early abort. 3 days is well above any phase window used on DevNet today and short enough that validators' slots and funders' DIN aren't locked for long. The final value goes into [#155](https://github.com/InfiniteZeroFoundation/DevNet/issues/155) with the other testnet parameters.

## 3. Contract size: this needs room made first

| Contract | `develop` 198a9b7 (Nov 29, via_ir, CI size gate) | Margin under EIP-170 | Above the 1,024 B fail line |
|---|---|---|---|
| `DINTaskCoordinator` | 23,534 B | 1,042 B | 18 B |
| `DINTaskAuditor` | 22,290 B | 2,286 B | 1,262 B |

The coordinator is already in the gate's warn band and only 18 B above its fail line, so it has effectively no room for anything new. Rough cost on the coordinator: `giStateChangedAt` and its write, `abortGI`, the timeout setter with bounds, three new errors, the `_startGI` and `releaseGIRegistrationSlots` condition changes, the stalled-tier S2 call and the auditor-slash flag come to an **estimated 500–800 B**, well past the fail line. The auditor side (`rewardDeposits`, `onGIAborted` with the shared slash helper, `refundAbortedRewards`) is roughly 300–450 B, which fits.

**Sequencing:** the T1/T2 dedup on `DINTaskCoordinator` ([#201](https://github.com/InfiniteZeroFoundation/DevNet/issues/201) Part A) has to land first, then the abort. The biggest candidate is deduplicating the T1/T2 paths: `commitT*`, `revealT*` and `finalizeT*Aggregation` are near-identical per tier. One tier-parameterised internal each (the `TierKind` enum already exists for the commit hash) should save well over 1 KB. That also leaves room for [#194](https://github.com/InfiniteZeroFoundation/DevNet/issues/194) and the #201 Part B slash reason, which add coordinator code too.

## 4. What this design leaves out

- **Skipping a single stuck batch and continuing the GI.** This was rejected as the default. T2 combines every T1 result, so continuing without one batch changes the model, and it needs its own rules for rewards and disputes. A full abort is simpler and matches the decided policy.
- **Who pays gas for an abort.** Nobody is reimbursed. Funders and blocked validators have the incentive to call it themselves.
- **Disputes open at abort time.** Bonds of disputes still active when the GI aborts are returned to the challengers. Nobody adjudicates, and since the challenger isn't at fault, the bond shouldn't be forfeited. This needs a check in the dispute paths during implementation.

## 5. Review answers (Abraham, PR #337, 2026-11-29)

1. Timeout: yes, 3 days default, owner-settable between 1 and 30 days (§2.6).
2. Emission refund: burn, not treasury (§2.3).
3. Auditors: non-revealers get S1 on abort once the GI has passed `LMSevaluationClosed` (§2.5). The slash logic sits in the auditor, which has room, so this isn't a size gap.
4. Size first: yes. The T1/T2 dedup ([#201](https://github.com/InfiniteZeroFoundation/DevNet/issues/201) Part A) lands before the abort PR (§3).

Added after review: the refund returns whatever token the pool holds, with the DIN pool and the emission refund marked 2.0-only and `reclaimAborted` to be reworked for the validator-only pool (§2.3); owner-caused stalls under fees are an open question for #340 B (§2.3).

## Verification plan (for the implementation PR)

- Unit tests:
  - abort reverts before the timeout and succeeds after it, from each stallable state
  - no early abort right after a transition
  - `startGI(gi + 1)` works after an abort
  - each funder gets back exactly what they deposited, and a second refund reverts
  - `DinEmission.reclaimAborted` burns exactly the emission deposited for the aborted GI (total supply drops by that amount, treasury unchanged)
  - `claimReward` reverts for the aborted GI
  - slots are released by a non-owner
  - stalled-tier non-revealers are S2-slashed and revealers are not
  - aborting at or after `LMSevaluationClosed` S1-slashes auditors who didn't reveal and not those who did; aborting before it slashes no auditor
  - S5 rings count the abort slashes
- Add an adversarial scenario to `P3Adversarial.t.sol`: 2 of 3 T1 aggregators withhold reveals, the GI aborts after the timeout, the next GI runs.
- Contract size gate in CI, and `dincli`: a `model-owner gi abort` (or any-role) command plus the `GIaborted` state in `dincli/cli/utils.py`.
