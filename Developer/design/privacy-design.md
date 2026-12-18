# Privacy design: local-model encryption, DP placement, and the IZP floor

**Status:** open PR for review by Umer and Abraham. Merge after the design is agreed and the follow-up issues are triaged.
**Last checked against `origin/develop` @ `d0ee459` (2026-11-30; §1, §3 re-checked 2026-12-04 after the second review of `21625aa`).**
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
| Encrypt local models | Everyone except the recipients: every auditor and aggregator **registered** for the GI, plus the model owner (§3.2) | A malicious recipient who copies and leaks a model — also untraceable |
| Encrypt T1 aggregates | Everyone except the recipients: every aggregator **registered** for the GI, plus the model owner (§3.3) | A malicious aggregator who copies and leaks a T1 aggregate — also untraceable |
| Differential privacy | The validators and the published global model | Nothing about the network/integrity side |

So encryption alone is not enough for sensitive data; DP alone does not stop plaintext models being downloaded by non-validators. Sensitive data needs **both**.

The recipient set is the whole registered pool, not the seats a validator ends up in. An aggregator who later sits in T2, stays in reserve or gets no seat can still read every local model of that GI, and every registered auditor can read every local model, not only its batch's. A client should treat "registered for this GI" as the audience.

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

**Decision:** encrypt to **every validator registered for the GI** at submission time, plus the model owner:

- every registered auditor (`dinAuditors[GI]` on `DINTaskAuditor`);
- every registered aggregator (`dinAggregators[GI]`), whatever seat it is given later;
- the model owner.

Nobody holds a T1 or T2 seat at submission time. Registration closes at state 9 and the client submits at state 10. T1 and T2 seats are assigned at state 19 (`autoCreateTier1AndTier2`). The seed they come from is `aggSeed`, locked after LMS evaluation closes. So the registered pool is the narrowest set a client can encrypt to when it submits. It includes future T2 members, the reserve and unseated registrants. §1 records that as the audience.

**Key readiness and versioning (v1).** Every recipient must have a non-empty X25519 key registered on `DinValidatorStake` (`getEncryptionKey`, `DinValidatorStake.sol:569-643`) before its registration window closes: aggregators by `DINaggregatorsRegistrationClosed` (state 7) and auditors by `DINauditorsRegistrationClosed` (state 9). The model owner's key must also be present by state 9. `dincli` snapshots the recipient key set when registration closes (state 9) and uses that snapshot for every envelope in the GI, so the key a validator has on record at close is the version that applies to the GI; a rotation after state 9 applies to later GIs only (§3.6), and the validator must keep the matching private key to decrypt this GI.

A missing key is a liveness problem, not a privacy one. **LMS must not open (state 10) while any registered recipient or the model owner has no key.** Registration tooling should call `registerEncryptionKey` before `registerDINaggregator`/`registerDINAuditor`; the model owner checks the snapshot before moving to `LMSstarted`, and `dincli` refuses to build or submit an envelope when a recipient key is missing. The current contracts allow a keyless registration and offer no way to remove a registrant, so v1 treats "all registrants keyed" as an admission precondition the owner enforces by not opening LMS; a contract-level gate (require a key at registration, or allow removal) is a follow-up if keyless registration becomes common.

Why not deliver keys only to the assigned seats later:

- liveness: the client must be online again after state 19, with a deadline;
- gaming: a client that sees its batch first can choose whether to release, or release only to friendly validators;
- disputes: a T1 dispute is recomputed by a fresh subgroup drawn from the **whole** registered pool, minus the disputed batch (`_assignFreshSubgroup`). That subgroup must be able to read the batch's local models, and nobody knows who it will be until the dispute is upheld.

Narrowing the audience to the assigned seats would need the owner or a committee to re-wrap keys after state 19 (a trusted key distributor), or threshold decryption. Both are long-term (§7, #399).

### 3.3 T1 aggregates

The **final global model stays public** (it is the product). DP, not encryption, is what protects the published global model against inference.

T1 aggregates are encrypted. That breaks the current consensus rule unless the agreement value changes. Today T1 aggregators commit, then reveal a CID, and the contract counts votes per exact CID (`t1Votes`, `revealT1Aggregation`). `finalizeT1Aggregation` picks the CID with the most votes; `slashAggregators` slashes every submitter whose CID differs from `finalCID` (`AGG_T1_BAD_CONSENSUS`). Encryption uses a fresh key and nonce, so two honest aggregators with identical weights produce **different envelope CIDs**. If they voted on envelope CIDs, the batch could tie or finalize on one envelope, and the honest aggregator with the other envelope would be slashed.

**Agreement value:** T1 aggregators commit and reveal the **plaintext content hash** of the aggregate, not the envelope CID:

- the hash is the CID of the canonical serialized weights, computed without uploading them (`ipfs add --only-hash` or equivalent). That is the same value aggregators agree on today, so deterministic serialization is already a requirement;
- the plaintext is **never pinned**; only the envelope is uploaded;
- voting, `finalCID`, `AGG_T1_BAD_CONSENSUS` and dispute recomputation (`settleRecomputation` compares against `finalCID`) keep working unchanged. Two honest aggregators reveal the same hash and are counted as one value.

**Envelope delivery:** each T1 aggregator also uploads its own envelope and passes its CID at reveal (a new `revealT1Aggregation` argument, emitted with `T1AggregationSubmitted`). The envelope CID is **not** part of the vote or the commit hash. Copying another aggregator's envelope gains nothing: it only holds the agreed aggregate.

**Recipients:** the same registered aggregator pool as §3.2, plus the model owner, not only the T2 seats. T2 seats are known before T1 aggregation starts, but a T2 dispute is recomputed by a fresh subgroup from the whole pool, and that subgroup needs the T1 aggregates. Those recipients can already read every local model, so this adds no new exposure.

**T2 verification:** for each T1 batch, a T2 aggregator takes the envelope of any aggregator whose revealed hash equals `finalCID`, decrypts it, recomputes the content hash and uses the aggregate only if it matches. If it does not match, it tries another majority aggregator's envelope. A batch fails only if **no** majority aggregator's envelope decrypts to `finalCID`. An aggregator who voted the right hash but published a bad envelope is not caught by `AGG_T1_BAD_CONSENSUS`. That is a junk-envelope case with the same evidence problem as §3.5, and no penalty applies until there is verifiable evidence for it.

**T2 recovery when no envelope is usable.** If T1 has finalized on `finalCID` but none of the winning-hash aggregators' envelopes decrypts to it, T2 has no input. Recovery relies on someone who still holds the plaintext: any T1 aggregator whose revealed hash equals `finalCID` can publish a fresh envelope, and the model owner can also do so after decrypting any valid envelope (the owner is a T1 recipient, above). T2 members verify a replacement by decrypting it and checking the content hash against `finalCID`, so the fallback rests on verifiability, not on trusting the submitter. T2 retries with the first verifiable replacement; if none appears before the resolution deadline, the GI ends through the existing abort path rather than hanging (No. 222).

`settleRecomputation` does **not** publish a replacement envelope: it takes the owner's verdict, uses `finalCID` only to identify which original submitters to slash, and emits `RecomputationSettled`. The replacement envelope is a separate, additive step (upload plus a new CID argument), independent of the dispute path.

The T2 result stays a plaintext CID, published as today.

### 3.4 Disputes

`resolveDispute` is `onlyOwner`, so the model owner is already the adjudicator — make the model owner a recipient (§3.2). Later, with a decentralised resolver, a disputed model's key can be revealed on-chain; that makes that one model public, which is acceptable for disputed models only.

### 3.5 Junk-key attack (main open design point)

A client can put a valid wrapped key in some recipients' slots and junk in others. Those auditors cannot decrypt, score differently from the rest, and look like outliers to median scoring and slashing.

Design for it explicitly: an auditor needs a way to prove "this key did not decrypt". Revealing the auditor's **unwrapped** key alone is **not** enough. A failed decryption under a presented key does not prove the key came from that auditor's slot, because a dishonest auditor could present any key and claim the client wrapped junk. The evidence must bind the presented value to the auditor's slot in the envelope. One candidate: the auditor reveals the X25519 shared secret for its slot, with a DLEQ (Chaum–Pedersen) proof that it matches its registered public key and the envelope's ephemeral key. The adjudicator can then re-derive the wrap key and check that it fails.

**Rule:** no penalty, for the client or for the auditor, rests on a failed decryption alone. Penalties need evidence the adjudicator can verify. Until that proof exists, an auditor whose slot does not decrypt flags the model and abstains from scoring it, rather than being scored as an outlier. The proof is a precondition for implementing #394 and is tracked there.

**Recording an excused abstention.** An adjudicated decryption failure must be able to cancel the `AUD_NO_VOTE` slash for that one vote without excusing the auditor's other votes. When an auditor presents slot-bound evidence and the model owner upholds it (the owner already adjudicates through the `onlyOwner` dispute resolvers), the contract marks that `(GI, batch, auditor, model)` vote as excused — a per-vote flag set by the owner's verdict, not a blanket exemption. `slashAuditors` then treats a missed vote as excused only when that flag is set for the exact model; any other missed vote still incurs `AUD_NO_VOTE` (`DINTaskAuditor.sol:1433-1469`). Acceptance case for No. 394: with a nonzero S1 penalty, the excused auditor keeps their stake, while an ordinary missed vote on a different model in the same batch still slashes.

### 3.6 Key rotation and compromise

Rotating an X25519 key protects only **future** GIs. Anything already encrypted to a compromised key stays readable; there is no revoking it after the fact. Test data has the same exposure today.

Mitigation (follow-up, not v1): a fresh X25519 key per GI (clients use the key registered for that GI) and a short retention policy.

### 3.7 Contract impact

- **Local models:** likely **no contract change** (envelope CID through `submitLocalModel`).
- **Key readiness (§3.2):** enforced off-chain by the model owner before opening LMS. A contract gate (require a key at registration, or allow removal of a keyless registrant) is a follow-up, not v1.
- **T1 aggregates:** one small change: `revealT1Aggregation` takes the envelope CID and emits it, outside the vote (§3.3). The agreement value stays a `bytes32` content hash, so commit, vote, finalize and slashing logic do not change. A T2 replacement envelope (§3.3) is a separate additive setter/argument and does not touch the vote or `settleRecomputation`. It is a `foundry/src` change, so it gets the peer + second-key review; watch the coordinator's EIP-170 margin.
- **Junk-key abstention (§3.5):** an adjudicated excused vote needs a per-vote flag in `DINTaskAuditor` so `slashAuditors` skips exactly that vote. Settle the flag with the proof.

The envelope needs a version/format marker so `dincli` and services can tell an encrypted envelope from a raw model file; keep that in the manifest/service contract, not on-chain.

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
| **DevNet 3.0 / testnet** | Depends on the data. If the invite-only cohort uses **public or synthetic** datasets only, record that as a testnet rule in #166 and encryption can wait. If **any partner brings personal data**, encryption, DP in `dincli`, and the IZP floor are all blockers. **Open (§9 item 7):** whether meeting the interim floor (mechanism, σ, clip; no formal ε) is enough to admit personal data, or whether the accountant (#397) and cumulative tracking (#398) must land first. |
| **Later** | Central or distributed DP, secure aggregation, threshold-decryption committee / TEEs, per-GI X25519 keys. |

## 8. Issue breakdown

From this doc, in posting order:

1. **#393 — Docs: local models and T1 aggregates are public today** — DevNet 2.0 blocker. Correct `client-onboarding.md`, the whitepaper summary's "encrypted updates"/"secure aggregation"/"privacy default", and state the truth plainly.
2. **#394 — Encrypt local models** — AES-256-GCM + X25519 envelope on IPFS, recipients = every registered auditor and aggregator + model owner (§3.2); key readiness and versioning, with LMS blocked until every recipient and the owner have a key (§3.2); T1 aggregators agree on the plaintext content hash and publish envelopes outside the vote, T2 verifies the decrypted aggregate against `finalCID` (§3.3); a replacement envelope when no winning envelope decrypts, else abort via No. 222 (§3.3); junk-key proof that binds the key to the slot and a per-vote excused abstention, no penalty without evidence (§3.5); per-GI keys as follow-up.
3. **#395 — Move DP into `dincli`** — reviewed mechanisms after `train`, `custom` escape hatch labelled unverified, `dincli` refuses below the IZP floor.
4. **#396 — IZP privacy floors by data type + `(ε, δ)` disclosure** — approval check plus `dincli` check; publish mechanism/σ/clip until the accountant exists.
5. **#397 — Privacy accountant and default `(ε, δ)`** — new issue because #279 is closed; #299 Option 2 points here; ping Tudor again.
6. **#398 — Track each client's cumulative ε across GIs** — after the accountant.
7. **#399 — Long-term privacy design** — central DP vs CID consensus, distributed DP, secure aggregation, threshold committee, TEEs.

Not new issues: #299 (update Option 2 to point at #397, add the `min_accuracy` warning to Option 1), #166 (add the testnet data rule once agreed).

## 9. Open decisions before implementation

1. Confirm the recipient set: every registered auditor and aggregator + model owner, for local models; registered aggregators + model owner for T1 aggregates (§3.2, §3.3).
2. Settle the junk-key proof: it must bind the presented key to the auditor's slot (e.g. shared secret + DLEQ proof); no penalty on a failed decryption alone (§3.5).
3. Confirm the contract scope: no change for local models; the T1 envelope-CID argument on `revealT1Aggregation`; the separate T2 replacement-envelope setter; the per-vote excused-abstention flag (§3.7); and how the envelope is versioned. Key readiness stays off-chain for v1 (§3.2).
4. Agree the testnet data rule wording for #166 (public/synthetic only vs personal-data blockers).
5. Decide S3 on/off for the cohort (related to #155; affects what auditors can learn).
6. Name the accountant owner (Tudor has not replied; the 12 Nov deadline passed).
7. Personal-data admission: is meeting the interim IZP floor (mechanism, σ, clip; no formal ε) enough to admit a personal-data partner, or must the accountant (#397) and cumulative ε tracking (#398) land first? Record the answer in #166 and #396.

## Appendix: facts checked

Checked with `git show`/`git grep` against `origin/develop` @ `d0ee459`:

- `submitLocalModel` / `LMSubmission.modelCID` — `DINTaskAuditor.sol:764-790`.
- `encryptedTestDataKey` — `DINTaskAuditor.sol:271`, `:1080`; X25519 keys — `DinValidatorStake.sol:569-643`.
- `resolveDispute` / `resolveTestDataDispute` `onlyOwner` — `DINTaskCoordinator.sol:1606`; `DINTaskAuditor.sol:1613`.
- `revealT1Aggregation` publishes `finalCID` / `T1BatchFinalized` — `DINTaskCoordinator.sol:942-1034`.
- T1 votes per exact CID — `t1Votes[_GI][_batchId][_aggregationCID]++` at `DINTaskCoordinator.sol:974`; `finalizeT1Aggregation` majority pick at `:981-1034`; `AGG_T1_BAD_CONSENSUS` slash on `cid != finalCID` at `:1272-1277`; `settleRecomputation` compares against `finalCID` at `:1680`.
- T1/T2 seats assigned at state 19 from the full `dinAggregators[_GI]` list — `autoCreateTier1AndTier2`, `DINTaskCoordinator.sol:601-709`; seed from `lockAggSeed` (`:1523`), anchored at LMS-evaluation close.
- Dispute recomputation subgroup drawn from the whole registered pool minus the disputed batch — `_assignFreshSubgroup`, `DINTaskCoordinator.sol:1788-1814`.
- GI ordinals — `DINShared.sol` `enum GIstates` (9 registration closed, 10 `LMSstarted`, 13 batches).
- `dincli` DP parsing — `dincli/cli/client.py:48-79`.
- DP mechanisms — `cache_model_0/services/client.py`.
- Manifest defaults — `cache_model_0/manifest.json` (`dp.parameters`, `min_accuracy: 50.0`, `eligibility_anomaly_gate`).
- Docs claims — `Documentation/public/guides/client-onboarding.md:5`; `Developer/design/whitepaper-summary.md:28,41,52,91`.
- #279 closed 2026-11-23.
