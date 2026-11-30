# Privacy design: local-model encryption, DP placement, and the IZP floor

**Status:** open PR for review by Umer and Abraham. Merge after the design is agreed and the follow-up issues are triaged.
**Last checked against `origin/develop` @ `d0ee459` (2026-11-30).**
**Related:** #299 (DP default), #166 (testnet readiness), #340 (validator income rule), #279 (closed — DP fixes), #154 (adversarial suite). Follow-up issues: #393–#399.

## 0. Why this exists

The network currently publishes every local model and every T1 aggregate. Nothing in the protocol keeps them private, and some public material says otherwise. That is an honest-labelling problem today and a blocker for any real or personal data later.

This doc settles three things privately before issues go public:

1. what we do **now** (correct the claims; keep DP off by default with a clear warning);
2. what **encryption** means here (it narrows the audience to validators; it is not a privacy guarantee on its own);
3. where **DP** lives and who sets the privacy level (shared `dincli` code, an IZP floor by data type).

It is deliberately a design note, not an implementation spec. Each section maps to an issue in §8.

## 1. Threat model

Integrity and confidentiality are different problems:

- **Integrity** is covered by staking, slashing, median scoring and the anomaly gate. A faked score or aggregate can be caught and slashed.
- **Confidentiality** is not covered. Downloading a model and inferring something from it leaves no trace, so it cannot be proven or slashed.

Encryption and DP solve different halves of confidentiality:

| Control | Protects against | Does **not** protect against |
|---|---|---|
| Encrypt local models / T1 aggregates | Everyone except the intended recipients (the validators) | A malicious recipient who copies and leaks a model — also untraceable |
| Differential privacy | The validators and the published global model | Nothing about the network/integrity side |

So encryption alone is not enough for sensitive data; DP alone does not stop plaintext models being downloaded by non-validators. Sensitive data needs **both**.

**Secure aggregation is out of scope for now.** Auditors score and screen each model individually (`eligibility_anomaly_gate`), which secure aggregation would prevent. It also needs clients to exchange keys and stay online across steps, and it would change how the T1/T2 "same CID" consensus cross-check works. It is a long-term option only (see §7).

## 2. Where we are today

| Fact | Evidence (`origin/develop` @ `d0ee459`) |
|---|---|
| Local models are uploaded unencrypted to IPFS and the plaintext CID is recorded on-chain | `foundry/src/DINTaskAuditor.sol:764` `submitLocalModel(bytes32 _clientModel, uint _GI)`; `LMSubmission.modelCID` |
| Anyone can fetch any client's model, not only validators | plaintext CID on IPFS, no access control |
| T1 aggregates are public too | `revealT1Aggregation` sets `b.finalCID` and emits `T1BatchFinalized(..., winningCID)` (`DINTaskCoordinator.sol:942`, `:1032-1034`); a small T1 batch leaks nearly as much as one model |
| Test-data encryption already uses the pattern we want | `encryptedTestDataKey[gi][batchId][auditor]` (`DINTaskAuditor.sol:271`); AES-256-GCM key wrapped to the auditor's X25519 key from `DinValidatorStake.encryptionKeys` (`DinValidatorStake.sol:569-643`) |
| Dispute resolution is centralised on the model owner | `resolveDispute` / `resolveTestDataDispute` are `onlyOwner` (`DINTaskCoordinator.sol:1606`; `DINTaskAuditor.sol:1613`) |
| DP mechanisms live in the model owner's service, not `dincli` | `cache_model_0/services/client.py` (`add_gaussian_noise`, `clip_weights`, `update_*`); `dincli/cli/client.py:48-79` only parses the `dp` block to pick the file |
| Default DP is off, but if switched on with the shipped parameters it destroys utility | `cache_model_0/manifest.json`: `enabled: false`, `noise_multiplier: 0.5`, `clipping_norm: 10.0` → σ = 5.0; #299 measures ~12% accuracy |
| The reference gate would then reject every model | `cache_model_0/manifest.json`: `min_accuracy: 50.0`, `eligibility_anomaly_gate` |
| Public docs over-claim privacy | `Documentation/public/guides/client-onboarding.md:5` ("while maintaining your privacy"); `Developer/design/whitepaper-summary.md:28,41,52,91` ("submits encrypted model updates", "secure aggregation", "data-owner encryption … privacy default") |
| `partner-introduction.md` is already honest | no privacy claim; use it as the tone to match |

Lifecycle ordering that the encryption design depends on: auditor registration closes at state 9 (`DINauditorsRegistrationClosed`), `LMSstarted` is 10, batches are created at 13 (`AuditorsBatchesCreated`) — see `foundry/src/DINShared.sol` `enum GIstates`.

## 3. Local-model encryption (encrypt, then reveal the key)

### 3.1 Scheme

Reuse the test-data pattern:

- client generates a fresh symmetric key `K` per model, encrypts the weights with **AES-256-GCM**;
- `K` is wrapped to each recipient's **X25519** public key (the key registered on `DinValidatorStake` for that GI);
- an **envelope** on IPFS holds the ciphertext plus one wrapped key per recipient (~90 bytes each);
- the envelope's CID goes through the existing `submitLocalModel`, so **v1 may need no contract change**.

On-chain per-client-per-validator key storage is rejected: clients × validators writes per GI is too expensive. The envelope keeps it to one CID per submission.

### 3.2 Who gets the key

Encrypt to **everyone registered for the GI at submission time**: auditors, T1 aggregators, and the model owner.

Why not release after batch assignment:

- liveness: the client must be online later, with a deadline;
- gaming: a client that sees its batch first can choose whether to release, or release only to friendly auditors.

The submission-time set is wider than strictly needed but simple and not gameable. Registration is already closed before `LMSstarted`, so the recipient set is known when the client submits.

### 3.3 T1 aggregates

T1 aggregates are encrypted to the **T2 aggregators**. The **final global model stays public** (it is the product). DP, not encryption, is what protects the published global model against inference.

### 3.4 Disputes

`resolveDispute` is `onlyOwner`, so the model owner is already the adjudicator — make the model owner a recipient (§3.2). Later, with a decentralised resolver, a disputed model's key can be revealed on-chain; that makes that one model public, which is acceptable for disputed models only.

### 3.5 Junk-key attack (main open design point)

A client can put a valid wrapped key in some recipients' slots and junk in others. Those auditors cannot decrypt, score differently from the rest, and look like outliers to median scoring and slashing.

Design for it explicitly: an auditor needs a way to prove "this key did not decrypt". Candidate: in a dispute, the auditor reveals their **unwrapped** key so anyone can show the ciphertext does not decrypt under it. This must be settled before implementation.

### 3.6 Key rotation and compromise

Rotating an X25519 key protects only **future** GIs. Anything already encrypted to a compromised key stays readable; there is no revoking it after the fact. Test data has the same exposure today.

Mitigation (follow-up, not v1): a fresh X25519 key per GI (clients use the key registered for that GI) and a short retention policy.

### 3.7 Contract impact

v1 likely needs **no contract change** (CID through `submitLocalModel`). The envelope needs a version/format marker so `dincli` and services can tell an encrypted envelope from a raw model file; keep that in the manifest/service contract, not on-chain.

## 4. Where DP runs

Move the mechanisms from each model owner's service into **`dincli`**:

1. the client service's `train` function returns weights (no noise);
2. `dincli` clips and adds noise using one of the reviewed mechanisms named in the manifest;
3. `dincli` uploads.

`dincli` already has the global model, which the `update_*` mechanisms need.

Custom services:

- keep a `custom` option, labelled **"no guarantee checked"**;
- do **not** allow `custom` for data types that have an IZP floor (§5).

Incentive note: noise is added on the client's device, so a model owner cannot remove it; they can only set the manifest parameters. A client who skips noise only harms their own privacy. The thing to control is therefore the manifest parameters — which is the IZP point.

## 5. Who sets the privacy level (IZP)

The IZP sets **minimum privacy levels by data type** (stricter for health, biometric and genetic data). A model owner declares the data type and may only be **stricter** than the floor.

Enforce in two places:

1. the DIN-Representative checks the manifest's `dp` block against the floor for the declared data type at approval;
2. `dincli` refuses to train or submit for a model whose manifest is below the floor for its data type.

(2) protects clients even if (1) is missed.

- **Checking the declared data type:** only at approval for now; there is no technical way to verify it.
- **Publishing the privacy level:** publish `(ε, δ)` once an accountant exists. Until then publish the mechanism, σ and the clip, and say "no formal ε". ε accumulates over every GI a client joins, so a per-GI number understates it — `dincli` should track each client's running total and warn (follow-up).

## 6. DP itself

### 6.1 Order

Option 1 of #299 now (docs, manifest and test only), Option 2 with the accountant. Since #279 is closed, Option 2 must point at a new accountant issue (§8, issue 5).

### 6.2 The `min_accuracy` warning

State it concretely. At the shipped defaults (σ = 5.0 at `clipping_norm` 10.0) accuracy drops to **~12%**. Every model then fails `min_accuracy: 50`, nobody gets aggregated, and nobody earns anything. That is a far more useful warning than "low utility".

### 6.3 Central vs distributed DP (long-term)

Once models are encrypted, central DP after aggregation is attractive because auditors can score models without noise. The catch: aggregators agree by producing the **same CID**, so the noise must be identical across aggregators; noise derived from a public seed can be subtracted by anyone and gives no privacy. Central DP therefore needs a **secret** noise seed (shared among aggregators, or added by one trusted party). Distributed DP needs secure aggregation, so it is further out. With only a handful of clients per GI, no setting gives both privacy and utility.

## 7. Phasing and blockers

| Phase | What is required |
|---|---|
| **DevNet 2.0** | The docs fix (issue 1) and #299 Option 1 if Robbert takes it (docs-only, low risk). Encryption is **not** a 2.0 blocker. |
| **DevNet 3.0 / testnet** | Depends on the data. If the invite-only cohort uses **public or synthetic** datasets only, record that as a testnet rule in #166 and encryption can wait. If **any partner brings personal data**, encryption, DP in `dincli`, and the IZP floor are all blockers. |
| **Later** | Central or distributed DP, secure aggregation, threshold-decryption committee / TEEs, per-GI X25519 keys. |

## 8. Issue breakdown

From this doc, in posting order:

1. **#393 — Docs: local models and T1 aggregates are public today** — DevNet 2.0 blocker. Correct `client-onboarding.md`, the whitepaper summary's "encrypted updates"/"secure aggregation"/"privacy default", and state the truth plainly.
2. **#394 — Encrypt local models** — AES-256-GCM + X25519 envelope on IPFS, recipients = registered auditors/T1 aggregators/model owner, T1→T2 encrypted, junk-key dispute path, per-GI keys as follow-up.
3. **#395 — Move DP into `dincli`** — reviewed mechanisms after `train`, `custom` escape hatch labelled unverified, `dincli` refuses below the IZP floor.
4. **#396 — IZP privacy floors by data type + `(ε, δ)` disclosure** — approval check plus `dincli` check; publish mechanism/σ/clip until the accountant exists.
5. **#397 — Privacy accountant and default `(ε, δ)`** — new issue because #279 is closed; #299 Option 2 points here; ping Tudor again.
6. **#398 — Track each client's cumulative ε across GIs** — after the accountant.
7. **#399 — Long-term privacy design** — central DP vs CID consensus, distributed DP, secure aggregation, threshold committee, TEEs.

Not new issues: #299 (update Option 2 to point at #397, add the `min_accuracy` warning to Option 1), #166 (add the testnet data rule once agreed).

## 9. Open decisions before implementation

1. Confirm the recipient set (registered auditors + T1 aggregators + model owner at submission time).
2. Settle the junk-key proof (reveal the unwrapped key in a dispute?).
3. Confirm v1 needs no contract change, and how the envelope is versioned.
4. Agree the testnet data rule wording for #166 (public/synthetic only vs personal-data blockers).
5. Decide S3 on/off for the cohort (related to #155; affects what auditors can learn).
6. Name the accountant owner (Tudor has not replied; the 12 Nov deadline passed).

## Appendix: facts checked

Checked with `git show`/`git grep` against `origin/develop` @ `d0ee459`:

- `submitLocalModel` / `LMSubmission.modelCID` — `DINTaskAuditor.sol:764-790`.
- `encryptedTestDataKey` — `DINTaskAuditor.sol:271`, `:1080`; X25519 keys — `DinValidatorStake.sol:569-643`.
- `resolveDispute` / `resolveTestDataDispute` `onlyOwner` — `DINTaskCoordinator.sol:1606`; `DINTaskAuditor.sol:1613`.
- `revealT1Aggregation` publishes `finalCID` / `T1BatchFinalized` — `DINTaskCoordinator.sol:942-1034`.
- GI ordinals — `DINShared.sol` `enum GIstates` (9 registration closed, 10 `LMSstarted`, 13 batches).
- `dincli` DP parsing — `dincli/cli/client.py:48-79`.
- DP mechanisms — `cache_model_0/services/client.py`.
- Manifest defaults — `cache_model_0/manifest.json` (`dp.parameters`, `min_accuracy: 50.0`, `eligibility_anomaly_gate`).
- Docs claims — `Documentation/public/guides/client-onboarding.md:5`; `Developer/design/whitepaper-summary.md:28,41,52,91`.
- #279 closed 2026-11-23.
