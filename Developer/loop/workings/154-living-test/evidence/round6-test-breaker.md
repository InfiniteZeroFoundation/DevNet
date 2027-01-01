# Breaker 3: 15 of 20 caught (one by luck), 5 survived

Baseline: 21 tests passed. I wrote the 40 candidates before reading the test (`work/candidates.txt`) and planted every odd one, with no swaps. `DinFairLaunchDistributor` was left out (not one of the seven shared contracts).

| Id | Contract | Change | Result | Message / reason |
|---|---|---|---|---|
| Y1 | TaskCoordinator | `setDINTaskAuditorAsSlasher`: authorization check dropped | SURVIVED (u) | never tried |
| Y2 | TaskCoordinator | stake floor `<` → `<=` | CAUGHT | R9 validator turned away |
| Y3 | TaskCoordinator | leftover T1 batch `>=` → `>` | CAUGHT | R9 number of T1 batches |
| Y4 | TaskCoordinator | T1 empty-seal check dropped | SURVIVED (u) | never tried |
| Y5 | TaskCoordinator | T1 quorum 2 → 1 | CAUGHT | R5 "#222 has changed" |
| Y6 | TaskCoordinator | false T2 result costs 30% of minimum stake | CAUGHT | R4 aggregator penalties |
| Y7 | TaskCoordinator | `openDispute`: active check dropped | CAUGHT | R10 challenge not refused |
| Y8 | TaskAuditor | deposit after settlement | CAUGHT | R1 money for unusable round |
| Y9 | TaskAuditor | `claimReward`: approved check dropped | CAUGHT | R7 paid for nothing |
| Y10 | TaskAuditor | second update per address | CAUGHT | R11 two updates |
| Y11 | TaskAuditor | too-few-active-auditors check dropped | CAUGHT (lucky) | R9 batch without auditors |
| Y12 | TaskAuditor | second reveal allowed | CAUGHT | R10 scored twice |
| Y13 | TaskAuditor | penalty checks sealed, not opened | CAUGHT | R4 auditor penalties |
| Y14 | TaskAuditor | `closeExpiredDispute` `<=` → `<` | SURVIVED (a) | last block never tried |
| Y15 | ValidatorStake | repeat-miss threshold `>=` → `>` | CAUGHT | R4 third miss |
| Y16 | ValidatorStake | waiting time dropped | CAUGHT | R2 left too early |
| Y17 | ValidatorStake | jail time dropped | CAUGHT | R2 out of jail early |
| Y18 | ModelRegistry | `approveModel`: coordinator-owner-changed check dropped | SURVIVED (u) | never tried |
| Y19 | ModelRegistry | `approveManifestUpdate`: stopped check dropped | SURVIVED (u) | only the request is tried |
| Y20 | DinCoordinator | purchase not added to `totalMinted` | CAUGHT | R1 count of INZ |

Survivors: 1 (a), 4 (u), 0 (b), 0 (c).

## Holes, worst first
1. **Y14 (a, R10), medium.** In the last block the owner may still answer, but anyone could close the challenge first and cost the pot 25%. Check: at exactly `d.expires`, closing fails.
2. **Y18 (u), medium-low.** Someone who sold the coordinator would still be registered as the model's owner and could request new papers. Check: request, transfer, approval fails.
3. **Y19 (u), low.** The representative could approve papers for a stopped model. Check: request, disable, approval fails.
4. **Y1 (u), low.** By reading: registration still requires both contracts to be authorized, so no round could start. Check: the call fails before authorization.
5. **Y4 (u), very low.** A zero seal can't be opened, so it only hurts its sender. Check: sealing zero fails.

I ran these five checks: all pass on the real code, and all fail with the five bugs planted together (`work/poc.log`, `work/five.log`; their source wasn't kept).

## Lucky catches
- **Y11:** only the random game caught it, at run 37 of 64. Of three reruns, one caught it and two didn't. Add by hand: three auditors join, one leaves, the draw fails with `TA_NotEnoughAuditors`.
- Every other message fits its bug. Y5's "known problem has changed, update the rules" could lead someone to edit the rules instead of finding the bug.

[removed: findings held for Abraham, see the hard limits in PROMPT.md]
