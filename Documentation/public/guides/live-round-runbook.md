# Run a live training round across machines

> **Status:** runbook for the live case study proposed in
> [Discussion No. 407](https://github.com/InfiniteZeroFoundation/DevNet/discussions/407)
> and on the [Dec 7 agenda](https://github.com/InfiniteZeroFoundation/DevNet/discussions/388).
> The commands below are current on `develop`; the event plan itself is not yet
> approved. For a single-machine dry run, use the Full GI workflow instead.

This guide walks one Global Iteration (GI) end to end with people on separate
machines, a public chain, and a shared IPFS backend. It is the operator view:
who runs which command, what state it moves the GI to, and what to do when a
step goes wrong. The canonical reference for every command is
[model-workflow.md](../workflows/model-workflow.md).

## 1. Roles and addresses

| Role | Count | Why |
|---|---:|---|
| Model owner | 1 | Runs the phases and funds the GI |
| Clients | 9 | `modelsPerBatch = 3` gives three audit batches; matches the Full GI run |
| Auditors | 6 | `auditorsPerBatch = 3`; one extra pair gives slack for a no-show |
| Aggregators | 9 | `T1_AGGREGATORS_PER_BATCH = 3` gives two T1 batches plus one T2 |
| **Total** | **25 addresses** | Across roughly 8–12 people; one person can run several roles |

Record which person owns which address. Batch assignment is random, so one
person may hold two seats in the same batch. That is fine for an all-honest
run, but note it for the analysis.

## 2. Before the day

1. **Install `dincli` from source** at the commit agreed for the event
   ([setup.md](../setup.md)), or run it in the `din-node` container instead
   (see [Running `dincli` in Docker](#running-dincli-in-docker-din-node)).
   Either way, every client, auditor and aggregator machine needs **Docker
   Engine** and a user that can run `docker`: training, evaluation and T1/T2
   aggregation always run in a `din-worker:dev` container on the host daemon.
2. **Point at the event network:**
   ```bash
   dincli system configure-network --network sepolia_op_devnet
   ```
3. **Configure IPFS** (each participant needs a provider):
   ```bash
   dincli system configure-ipfs --provider filebase
   ```
   See [ipfs.md](ipfs.md) for the other backends.
4. **Run preflight** on every machine:
   ```bash
   python scripts/preflight.py --network sepolia_op_devnet
   ```
5. **Warm the worker image and packages.** The first `train-lms` pulls the
   pinned packages (torch is a large download and very slow on a Raspberry
   Pi). Do it before the session, not during it. Build the image from the repo
   root:
   ```bash
   docker build -f dincli/docker/worker/Dockerfile -t din-worker:dev .
   ```
   `preflight.py` does not check Docker, so confirm `docker info` works too.
6. **Run the determinism pre-check** (No. 405). On each hardware type, run the
   same T1 aggregation and compare output hashes. If they differ, honest
   aggregators would be slashed in the session. Resolve that before the day.
7. **Fund the addresses.** Each address needs test ETH for gas. Validators get
   their 10 DIN stake through the devnet on-ramp:
   ```bash
   dincli aggregator dintoken buy 0.00001   # or `auditor dintoken buy ...`
   dincli aggregator dintoken stake 10
   dincli aggregator dintoken read-stake
   ```
8. **Record role → address** in the session notes.

### Running `dincli` in Docker (`din-node`)

Participants who would rather not install Python can run `dincli` in the
`din-node` container. The full operator runbook is
[dincli/docker/node/README.md](../../../dincli/docker/node/README.md); read its
security section first, because the container gets the host Docker socket
(root-equivalent access to the host).

```bash
cd dincli/docker/node
cp .env.example .env    # set DIN_STATE_DIR (absolute path), DOCKER_GID, DIN_UID, DIN_GID
source .env && mkdir -p "$DIN_STATE_DIR"
docker build -f ../worker/Dockerfile -t din-worker:dev ../../..   # warm the worker image
docker compose up -d --build
docker compose exec din-node dincli --network sepolia_op_devnet system configure-network
docker compose exec din-node dincli system register-wallet --connect
```

Then prefix every command in this guide with `docker compose exec din-node`,
for example `docker compose exec din-node dincli client train-lms ...`.

- All wallet, config and cache state lives under `DIN_STATE_DIR` (the compose
  file sets `XDG_CONFIG_HOME` and `XDG_CACHE_HOME` there), not in
  `~/.config/dincli`. A host install can do the same by exporting those two
  variables, which keeps an event's state apart from a participant's own.
- The image installs `dincli` from the checked-out source as a fixed copy.
  After moving to the event commit, rebuild with `docker compose up -d --build`.
- The container's main process is the `dind` daemon (`dind start`), which runs
  alongside the manual commands.

## 3. Deploy (separate and throwaway)

Use a fresh deploy of `develop` for the case study, separate from the DevNet
2.0 deploy (No. 284). Its addresses go only to participants.

```bash
# after DeployPlatform.s.sol has broadcast
dincli system import-deployments --file <case-study-deployments.json>
```

A team test key acts as DIN-Representative for this deployment only. It holds
no production authority.

## 4. The round, phase by phase

The conductor (model owner) announces each phase and its time box. The GI
state is visible with:

```bash
dincli task gi show-state <model_id>
```

### 4.1 Fund and start the GI — `GIstarted` (5)

```bash
# model owner, from the model-owner wallet
dincli model-owner rewards deposit <model_id> --amount <din_amount>
# or add protocol issuance
dincli model-owner rewards fund-emission <model_id>
dincli model-owner gi start <model_id>
```

`gi start` refuses an empty GI pool. In DevNet 2.0 the pool is DIN-denominated
and the client share is 0% at launch.

### 4.2 Aggregator registration — states 6 → 7

```bash
# model owner
dincli model-owner gi reg aggregators-open <model_id>

# each aggregator
dincli aggregator register <model_id>

# model owner
dincli model-owner gi show-registered-aggregators <model_id>
dincli model-owner gi reg aggregators-close <model_id>
```

### 4.3 Auditor registration — states 8 → 9

```bash
# model owner
dincli model-owner gi reg auditors-open <model_id>

# each auditor (register the encryption key once per wallet)
dincli auditor register <model_id>
dincli auditor register-encryption-key

# model owner
dincli model-owner gi show-registered-auditors <model_id>
dincli model-owner gi reg auditors-close <model_id>
```

A wallet that is an aggregator in this GI cannot also register as an auditor.
An auditor without a key cannot be given test data (see §5).

### 4.4 Local Model Submission — states 10 → 11

```bash
# model owner
dincli model-owner lms open <model_id>

# each client: put data at the path below, then train and submit
dincli client create-client-dataset-dir <model_id>
# <CACHE_DIR>/sepolia_op_devnet/model_<model_id>/dataset/clients/<address>/data.pt
dincli client train-lms <model_id>
dincli client submit-lm <model_id>

# model owner
dincli model-owner lms show-models <model_id>
dincli model-owner lms close <model_id>
```

`dincli system get-cache-dir` prints `CACHE_DIR`.

### 4.5 Auditor batches, test data, and the owner key — states 11 → 12 → 13 → 14

```bash
# model owner
dincli model-owner auditor-batches create <model_id>
dincli model-owner auditor-batches show <model_id>
dincli model-owner auditor-batches create-testdataset <model_id> --submit
```

The first `create-testdataset --submit`, and any run after the owner key
changes, writes `owner_encryption_pubkey` into the model-cache manifest. Publish
it before evaluation opens, or remote auditors will skip decryption:

```bash
dincli task model-owner update-manifest-request <model_id> \
  --manifestpath <CACHE_DIR>/sepolia_op_devnet/model_<model_id>/manifest.json
# wait for: dincli dinrep registry approve-manifest-update <request_id>
```

Only the public key goes in the manifest.

### 4.6 Auditor evaluation — states 15 → 16 → 17

```bash
# model owner
dincli model-owner lms-evaluation start <model_id>
dincli model-owner lms-evaluation show <model_id> --auditors --models

# each auditor: commit
dincli auditor lms-evaluation show-batch <model_id>
dincli auditor lms-evaluation evaluate <model_id> --submit

# model owner: close commit, open reveal
dincli model-owner lms-evaluation start-reveal <model_id>

# each auditor: reveal from the same machine that committed
dincli auditor lms-evaluation reveal <model_id>

# model owner
dincli model-owner lms-evaluation show <model_id> --models
dincli model-owner lms-evaluation close <model_id>
```

### 4.7 T1 and T2 aggregation — states 18 → 19 → 20 → 21 → 22 → 23 → 24 → 25

```bash
# model owner: create batches and open T1 commit
dincli model-owner aggregation create-t1nt2-batches <model_id>
dincli model-owner aggregation show-t1-batches <model_id> --detailed
dincli model-owner aggregation T1 start <model_id>

# each aggregator: commit T1
dincli aggregator show-t1-batches <model_id> --detailed
dincli aggregator aggregate-t1 <model_id> --submit

# model owner: open T1 reveal
dincli model-owner aggregation T1 start-reveal <model_id>

# each aggregator: reveal T1
dincli aggregator reveal-t1 <model_id>

# model owner: close T1, open T2 commit
dincli model-owner aggregation show-t1-batches <model_id> --detailed
dincli model-owner aggregation T1 close <model_id>
dincli model-owner aggregation T2 start <model_id>
dincli model-owner aggregation show-t2-batches <model_id> --detailed

# each aggregator: commit T2
dincli aggregator show-t2-batches <model_id> --detailed
dincli aggregator aggregate-t2 <model_id> --submit

# model owner: open T2 reveal
dincli model-owner aggregation T2 start-reveal <model_id>

# each aggregator: reveal T2
dincli aggregator reveal-t2 <model_id>

# model owner: close T2 and score the new global model
dincli model-owner aggregation show-t2-batches <model_id> --detailed
dincli model-owner aggregation T2 close <model_id>
dincli model-owner aggregation T2 set-score <model_id>
```

Run `set-score` **before** slashing. `slash auditors` uses the score and asks
for confirmation if it still reads 0.

### 4.8 Slashing, end, claims, and slots — states 26 → 27 → 28

```bash
# model owner
dincli model-owner slash auditors <model_id>
dincli model-owner slash aggregators <model_id>
dincli model-owner gi end <model_id>

# each eligible participant
dincli rewards claim <model_id> --gi <gi>
dincli rewards withdraw <model_id>

# model owner: free the ended GI's registration slots
dincli model-owner gi release-slots <model_id>
```

### 4.9 Disputes

Test data (batch auditors only, before the pool settles):

```bash
dincli auditor dispute-test-data <model_id> --batch <batch_id>
dincli model-owner disputes resolve-test-data <model_id> --gi <gi> --batch <batch_id>
dincli model-owner disputes close-expired <model_id> --gi <gi> --batch <batch_id>
dincli model-owner disputes reassign-test-data <model_id> --batch <batch_id>
```

Aggregation (any active validator, within the dispute window):

```bash
dincli aggregator dispute <model_id> --tier t1|t2 --batch <batch_id>
dincli model-owner disputes resolve-aggregation <model_id> --gi <gi> --tier t1|t2 --batch <batch_id> --upheld|--rejected
dincli model-owner disputes settle-recomputation <model_id> --gi <gi> --tier t1|t2 --batch <batch_id> --confirmed|--dismissed
dincli model-owner disputes expire <model_id> --gi <gi> --tier t1|t2 --batch <batch_id>
dincli aggregator claim-dispute-bond <model_id>
```

## 5. Edge cases

| Symptom | What happens | What to do |
|---|---|---|
| An auditor has no encryption key | `create-testdataset --submit` stops and names the keyless auditor | Run `dincli auditor register-encryption-key` for that wallet, then retry |
| A wallet registered as an aggregator tries to audit | Registration is refused | Use a separate wallet for the auditor role |
| Auditor batch seed never locks | On an idle `local` Anvil the anchor block is never mined | Use a block-producing Anvil (`foundry/anvil.sh`); on OP Sepolia it is a few seconds |
| A commit is never revealed | The submission is slashed as missed | Reveal from the same machine (the salt is in the local cache); do not switch machines mid-round |
| `create-testdataset --submit` fails for some batches | It prints the batch IDs, skips the assigned flag, exits non-zero | Retry only those batches: `--submit --batch <id> --batch <id>` |
| Auditors skip decryption | The owner key is missing from the manifest at the on-chain CID | Publish the updated manifest and wait for DIN-Representative approval before evaluation |
| A test-data dispute is upheld after `gi end` | The penalty is zero because the pool is already settled | Resolve or close pending test-data disputes before `gi end` |
| An aggregation dispute is upheld | Only the fresh subgroup is recorded on-chain | Coordinate the recomputation off-chain and call `settle-recomputation` before anyone calls `expire` |
| An upheld dispute passes `resolutionDeadline` | Anyone can `expire`, which slashes all three fresh-subgroup members | Settle first; `settle-recomputation` has no deadline check until `expire` runs |
| A T1/T2 batch never reaches reveal quorum | The batch is not finalized and the GI can stall (No. 222; design in PR No. 337) | The case study uses a throwaway deploy; redeploy if a GI is stuck |
| A registered validator does not show up | Missed duties are slashable | Six auditors for three per batch leaves slack; decide in advance how no-shows are handled |
| One person holds two seats in a batch | Random assignment can do this | Fine for an all-honest run; record it for the analysis |
| An address runs out of test ETH | The transaction fails | Top up from the faucet; stake needs ETH for the on-ramp and gas |
| IPFS upload or download fails | The command errors; retry is safe before the on-chain submit | Retry, check provider limits, and keep the timestamped logs |
| Honest aggregators disagree on the T1 hash | They would be slashed for a consensus mismatch | Stop: this is the No. 405 determinism issue; resolve it before the session |
| `set-score` runs after slashing | The slash used a stale (possibly zero) score | Run `set-score` before `slash auditors` |

## 6. What to measure

| Metric | Source |
|---|---|
| Setup time per person, and where the docs failed | Self-reported in the session thread |
| Time per phase | `GIStateChanged` event timestamps (`DINTaskCoordinator.sol`) |
| Gas per action and per role | Transaction receipts for the case-study contracts |
| IPFS upload and fetch times | `dincli` console logs, run under `ts` or similar |
| Training time per hardware type | Worker job start/end times from the logs |
| Admission | `AuditScoreSubmitted` / `EligibilityVoted` events and `approvedModelIndexes` |
| Model quality | `getscoreforGM` accuracy per GI versus genesis |
| Aggregation agreement | T1/T2 revealed CIDs: did every honest aggregator match? |
| Penalties and incidents | `ValidatorSlashed` events plus an incident log per the runbook |

## 7. Success criteria

- At least one GI reaches `GIended` using only the normal owner phase commands,
  with no manual fixes or redeploy.
- The new global model's accuracy is at or above the previous one.
- No honest participant is slashed, or every slash is explained and has an
  issue.
- Every metric in §6 is captured.
- A short case-study write-up lands in the repo and feeds No. 284, No. 166 and
  the issues it touches.

## 8. Open decisions for the Dec 7 session

From Discussion No. 407:

1. Confirm the separate throwaway deployment, and who holds its deployer key.
2. Name the conductor, on-call, and comms roles for the day.
3. Set dates for the team-only run and the invited session.
4. Confirm the participant list and hardware mix (at least one x86, one Apple
   Silicon, one ARM).
5. Name the owner of the measurement script and the write-up.
