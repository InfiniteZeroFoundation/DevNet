# Model_0 — InfiniteZero Network Protocol

> [!TIP]
> Hit an error or get stuck anywhere in this guide? Post it in the
> [DevNet 2.0 pre-launch discussion](https://github.com/InfiniteZeroFoundation/DevNet/discussions/102).

Welcome to the onboarding guide for **Model_0** on the InfiniteZero Network.

Planning a different model or dataset? Read [What can I train on DIN?](what-can-be-trained.md) to understand the tested reference, custom-service path, and practical limits.

InfiniteZero Network devnet has been launched as `sepolia_op_devnet`.

Model_0 is the first active model registered on the InfiniteZero Network and serves as the pioneer deployment of InfiniteZero's  model-specific smart contracts.

The InfiniteZero Network coordinates decentralized AI training, auditing, aggregation, and validation through Ethereum smart contracts, off-chain distributed compute, and decentralized storage.

---

# 🧭 Protocol Overview

Model_0 operates through recurring **Global Iterations (GI)**.

Each Global Iteration represents a complete decentralized training cycle coordinated by Ethereum smart contracts.

A typical iteration includes:

1. Clients train local models on their own datasets
2. Local model updates are submitted to IPFS and referenced on-chain
3. Auditors independently evaluate the submitted local models and approve (or reject) them.
4. Approved local models are batched and assigned to aggregators for aggregation.
5. Aggregators aggregate assigned T1 and subsequently T2 aggregation batches.
6. The resulting global model is finalized and published
7. The next iteration begins using the updated global model

This process enables decentralized, verifiable, and scalable collaborative AI training without centralizing participant data.

---

# 🌐 What is `sepolia_op_devnet`?

To simplify onboarding, we refer to our devnet as:

> **`sepolia_op_devnet` = Optimism Sepolia testnet + DIN deployed contracts**

So when you see:

```env
SEPOLIA_OP_DEVNET_RPC_URL=<your_rpc_url>
```

It means:

* You are connecting to **Optimism Sepolia**
* And interacting specifically with **DIN protocol contracts deployed there**

---


# Current Status

> [!NOTE]
> This guide documents Model_0's protocol flow as implemented on the
> `develop` branch, which can be ahead of what is actually deployed on the
> live `sepolia_op_devnet` network — including which Global Iteration is
> open and whether aggregator/auditor steps use the commit-then-reveal flow
> described below (added after the initial devnet deployment). Always
> confirm the live state yourself before acting:
>
> ```bash
> dincli task gi show-state 0
> ```

---

# 🔐 Security Model

The InfiniteZero Network is secured by Ethereum smart contracts deployed on Sepolia OP Devnet.

Ethereum acts as the source of truth for:

* Participant registration
* State transitions
* Submission coordination
* Staking logic
* Validation rules
* Protocol enforcement

### On-chain responsibilities

| Layer               | Responsibility                               |
| ------------------- | -------------------------------------------- |
| Ethereum (on-chain) | Coordination, state, validation, enforcement |
| IPFS/Filebase       | Model artifacts and decentralized storage    |
| Off-chain compute   | Training, aggregation, auditing              |
| Participants        | Execute computation and submit results       |

---

### Core guarantee

The protocol's coordination and data-availability layers are **verifiable end-to-end**:

- Ethereum enforces correctness, coordination, and finality  
- IPFS ensures reproducible and distributed data availability  
- Off-chain compute enables scalable ML execution  

> 💡 Trust is shifted from participants to cryptographic enforcement on-chain. Staking exists to add economic enforcement on top of that, but fee, issuance and slashing parameters are still under active development — see "Current Devnet Scope" further down this guide — so treat "economic enforcement" as a protocol goal, not yet a fully live guarantee.

# 📦 Data Availability Layer (IPFS via Filebase)

The protocol uses IPFS (commonly through Filebase) as a decentralized storage layer for protocol artifacts.

This includes:

* Local model uploads
* Aggregated/global model artifacts
* Manifest or scripts artifacts
* Aggregation outputs


---

# 🎭 Participation Model

You can take on one or more of these roles ([what each word means](glossary.md)):

1. Aggregators
    - Aggregate Tier 1 and Tier 2 batches of models
2. Auditors
    - Independently evaluate the submitted local models and approve (or reject) them.
3. Clients
    - Train local models on local datasets
    - Submit local model updates to the network

> 💡 One person can act as Client, Auditor and Aggregator at once by using several accounts. One address can't be both an auditor and an aggregator in the same round.

---

# 🧠 Validator Model (No Mining)

This system does not use mining or Proof-of-Work.

Instead, it uses a role-based validation model coordinated through Ethereum smart contracts on `sepolia_op_devnet`.

* Clients train and submit local model updates
* Auditors independently evaluate the submitted local models and approve (or reject) them.
* Approved model updates are batched and assigned to aggregators
* Aggregators aggregate assigned T1 and subsequently T2 aggregation batches.
* Ethereum finalizes accepted protocol state transitions

> 💡 Auditors and aggregators together are called **validators**.

---

# 💻 System Requirements

Participating in Model_0 on the InfiniteZero Network is lightweight and does not require specialized hardware.

### Minimum Requirements

* RAM: 4 GB
* Disk: ~30 GB
* CPU: Standard CPU (GPU not required)
* Python 3 + virtual environment

### Dependencies

* `dincli`
* Python ML/runtime dependencies (~5 GB virtual environment)

> 💡 Typical setup time is around 10–15 minutes for users familiar with Python environments.

---

# ⚠️ Current Devnet Scope

The current devnet primarily focuses on:

* Decentralized coordination
* Distributed training
* Aggregation workflows
* Validation workflows
* Ethereum-enforced protocol state transitions

Validators stake DIN to register, misbehaving or absent validators can be slashed, and each GI has a pool that the model owner funds before starting it. In DevNet 2.0, that pool is funded in DIN by the model owner's fee and may also receive DIN issuance. This is an interim arrangement: after 2.0, fees move to the chain's native currency and DIN remains the staking token, with new DIN entering through issuance. Data owners (clients) receive no share of the GI pool at launch. Eligible validators claim their share after the GI ends with `dincli rewards claim <model_id> --gi <gi>` and `dincli rewards withdraw <model_id>`. Pool splits, bond sizes and other economic parameters may change between devnet phases.

### Terms

| Term | Meaning |
|---|---|
| **Fees** | What a model owner pays for a training round. In DevNet 2.0, the fee funds the DIN-denominated GI pool; after 2.0, fees move to the chain's native currency. |
| **Issuance** | New DIN created on a schedule by the protocol and added to the GI pool in DevNet 2.0. |
| **Contribution** | The measured work validators do; it determines their share of fees and issuance. |
| **Gas** | Transaction costs paid to the chain in its native currency, separate from protocol fees. |
| **Slashing** | A penalty on stake for misbehaviour; it is separate from fees and issuance. |

---

# 🌐 Community Channels

### Telegram

* Announcements
* Coordination
* Community support

https://t.me/+h46VS3AnO384ZGI8

### Signal

* Technical discussions
* Coordination
* Protocol updates

https://signal.group/#CjQKICVqJ0Ri3KGCZOsf8A3dhmg8GC_vc1MBmBrq0JV7lIr6EhBCOwElVHvE0swjO8kSk7ky

> ⚠️ Global Iteration updates and onboarding assistance are shared regularly.

---

## Faucet Access (Sepolia Optimism)

To participate in the InfiniteZero Network devnet, you will need Sepolia Optimism ETH for transaction fees.

You can request testnet tokens from the following official faucets:

* [Optimism Faucet](https://console.optimism.io/faucet)
* [Chainlink Faucet (Optimism Sepolia)](https://faucets.chain.link/optimism-sepolia)
* [LearnWeb3 Faucet](https://learnweb3.io/faucets/optimism_sepolia/)
* [ETHGlobal OP Sepolia Faucet](https://ethglobal.com/faucet/op-sepolia-11155420)
* [Alchemy Optimism Sepolia Faucet](https://www.alchemy.com/faucets/optimism-sepolia)

If you are unable to obtain funds through the faucets above, you may also request Sepolia Optimism ETH through the InfiniteZero Foundation Telegram and Signal community groups.

---


# 🩺 Environment Preflight Check

> **For contributors working from a clone of this repo.** Participants who
> installed dincli from the wheel (per [setup.md](setup.md)) can skip this
> section — forge and anvil are not required for network participation.

Before starting development, verify your environment with:

```bash
python3 scripts/preflight.py
```

The script checks each of the following and prints `[OK]`, `[WARN]`, or `[MISSING]` with a fix hint:

| Check | Pass condition |
|-------|----------------|
| Python version | ≥ 3.12 |
| `forge` on PATH | Foundry installed |
| `anvil` on PATH | Foundry installed |
| `foundry/node_modules` | `cd foundry && npm ci` has been run |
| `eth-account`, `py-multibase`, `web3` | importable after `pip install -e .` |
| `torch` | importable after `pip install -e .[test]` (optional — tests skip without it) |

Exits 0 when all required checks pass; exits 1 if Python is below 3.12,
`forge` or `anvil` is missing, `foundry/node_modules` is absent, or a core
package (`eth-account`, `py-multibase`, `web3`) cannot be imported. Missing
optional `torch` only warns and does not fail preflight.

To also verify the configured RPC endpoint and the IPFS config, run:

```bash
python3 scripts/preflight.py --network sepolia_op_devnet
# or: python3 scripts/preflight.py --network local
```

With `--network`, preflight uses dincli's RPC lookup. It reads
`<NAME_UPPER>_RPC_URL` from the shell or the current directory's `.env`,
then checks `networks.<name>.rpc_url` in dincli's `config.json`. A shell
variable set to an empty string skips `.env` and goes straight to
`config.json`. If the SDK cannot be imported, only the shell and `.env`
are checked for the RPC URL. If the SDK is available but python-dotenv
is missing, preflight uses its built-in `.env` reader. The IPFS config
check still requires dincli.

When network checks are requested, missing RPC
configuration, an unreachable endpoint or invalid RPC response, and unresolved
or incomplete IPFS configuration also cause exit 1. A reachable RPC reporting
an unexpected chain ID remains a warning.

---

# ⚙️ DIN CLI Installation and Setup

Before participating, ensure dincli is correctly installed and configured.

Please read:

https://github.com/InfiniteZeroFoundation/DevNet/blob/develop/Documentation/public/setup.md

### Initialize DIN CLI

```bash
dincli system init
```

### Environment Configuration

Set RPC URL in `.env`:

```env
SEPOLIA_OP_DEVNET_RPC_URL=<your_rpc_url>
```

Add Ethereum private keys:

> **⚠️ Local development only.** The `ETH_PRIVATE_KEY_<n>` pattern stores raw
> private keys in plaintext. Production validators: use the encrypted keystore
> instead — see [wallet-setup.md](./guides/wallet-setup.md).

```env
ETH_PRIVATE_KEY_0=...
ETH_PRIVATE_KEY_1=...
```

> `dincli system init` (above) defaults demo mode off, so `register-wallet --account <n>`
> below reads straight from these `.env` keys. If you'd rather use a well-known local
> Hardhat dev key instead of your own, use `dincli system connect-demo-wallet --account <n>`
> (requires `dincli system configure-demo --mode yes`) in place of `register-wallet` in the
> steps below.

### Recommended

* Use Filebase as your IPFS provider

---

# 🧩 Aggregators

### Step 1: Explore Model

```bash
dincli task explore 0
```

### Step 2: Check Global Iteration State

```bash
dincli task gi show-state 0
```

### Step 3: Register (if state = `DINaggregatorsRegistrationStarted`)

```bash
# Register wallet (example: account index 0; saved as 'default', the active fallback)
dincli system register-wallet --account 0

# Check ETH balance
dincli system --eth-balance

# Buy DIN tokens
dincli aggregator dintoken buy 0.00001

# Stake tokens
dincli aggregator dintoken stake 10

# Verify stake
dincli aggregator dintoken read-stake

# Register as aggregator
dincli aggregator register 0
```

### Step 4: Check Global Iteration State

```bash
dincli task gi show-state 0
```

### Step 5: Check your Aggregation Batch (if state = `T1nT2Bcreated`)

If the state is still `LMSevaluationClosed`, lock the batch-assignment seed first (this moves it to `AggSeedLocked`; the model owner then creates the batches):

```bash
dincli aggregator lock-seed 0
```

```bash
# Check T1 batch assigned to you
dincli aggregator show-t1-batches 0 --detailed

# Check T2 batch assigned to you
dincli aggregator show-t2-batches 0 --detailed
```

---

### Step 6: Check Global Iteration State

```bash
dincli task gi show-state 0
```

### Step 7: Aggregate your T1 Batch (commit if state = `T1AggregationStarted`, reveal if `T1AggregationRevealStarted`)

```bash
# show the aggregator its assigned t1 batches if assigned
dincli aggregator show-t1-batches 0 --detailed

# aggregate the assigned t1 batches and commit a hidden hash of the result
dincli aggregator aggregate-t1 0 --submit

# once the model owner opens the T1 reveal window: reveal your commit
dincli aggregator reveal-t1 0
```

---

### Step 8: Aggregate your T2 Batch (commit if state = `T2AggregationStarted`, reveal if `T2AggregationRevealStarted`)

```bash
# show the aggregator its assigned t2 batches if assigned
dincli aggregator show-t2-batches 0 --detailed

# aggregate the assigned t2 batches and commit a hidden hash of the result
dincli aggregator aggregate-t2 0 --submit

# once the model owner opens the T2 reveal window: reveal your commit
dincli aggregator reveal-t2 0
```

> ⚠️ Aggregation is commit-then-reveal: a commit that is never revealed is slashed like a missed submission. Reveal from the same machine you committed from; the salt is cached locally.

### Step 9: Claim your GI pool share (once state = `GIended`)

```bash
# credit your share of GI <gi> (the GI you took part in), then withdraw it
dincli rewards claim 0 --gi <gi>
dincli rewards withdraw 0
```

> 💡 T1 and T2 batch assignments depend on the current Global Iteration state and protocol allocation logic. A registered aggregator may not receive a batch in every iteration.

---

# 🛡️ Auditors

### Step 1: Explore Model

```bash
dincli task explore 0
```

### Step 2: Check Global Iteration State

```bash
dincli task gi show-state 0
```

### Step 3: Register (if state = `DINauditorsRegistrationStarted`)

```bash
# Register wallet (saved as 'default', the active fallback)
dincli system register-wallet --account 0

# Check ETH balance
dincli system --eth-balance

# Buy DIN tokens
dincli auditor dintoken buy 0.00001

# Stake tokens
dincli auditor dintoken stake 10

# Verify stake
dincli auditor dintoken read-stake

# Register as auditor
dincli auditor register 0

# Once per wallet: register the encryption key your batch's test data is encrypted to
dincli auditor register-encryption-key
```

---

### Step 4: Check Global Iteration State

```bash
dincli task gi show-state 0
```

### Step 5: Check your Auditor Batch (if state = `AuditorsBatchesCreated` or `AuditTestDataAssigned`)

If the state is still `LMSclosed`, lock the batch-assignment seed first (this moves it to `AuditSeedLocked`; the model owner then creates the batches):

```bash
dincli auditor lock-seed 0
```

```bash
dincli auditor lms-evaluation show-batch 0
```

If a batch is shown, you will soon be required to audit it. The model owner then assigns each batch its test data (`AuditTestDataAssigned`) and opens evaluation.

---

### Step 6: Check Global Iteration State

```bash
dincli task gi show-state 0
```

### Step 7: Audit your assigned batch (commit if state = `LMSevaluationStarted`, reveal if `LMSevaluationRevealStarted`)

```bash
# check your assigned batch
dincli auditor lms-evaluation show-batch 0

# audit your batch (scripts run automatically) and commit a hidden hash of each score
dincli auditor lms-evaluation evaluate 0 --submit

# once the model owner opens the reveal window: reveal your scores
dincli auditor lms-evaluation reveal 0
```

> ⚠️ Scoring is commit-then-reveal: a commit that is never revealed is slashed as a missed vote. Reveal from the same machine you committed from; the salt is cached locally.

### Step 8: Claim your GI pool share (once state = `GIended`)

```bash
# credit your share of GI <gi> (the GI you took part in), then withdraw it
dincli rewards claim 0 --gi <gi>
dincli rewards withdraw 0
```
> 💡 Auditor batch assignments depend on the current Global Iteration state and protocol allocation logic. A registered auditor may not receive a batch in every iteration.

---


# 🤖 Clients


* Train local models using their dataset partition
* Submit model updates to the network

## 📊 MNIST Dataset Distribution

Model_0 uses the **MNIST dataset**, which is integrated into `dincli` for ease of use for clients. If you have your own MNIST dataset please proceed to **Dataset Requirements** subsection. Otherwise you can distribute the dataset as follows:

### 📦 Distribute Dataset

```bash
dincli system dataset distribute-mnist \
  --seed <seed> \
  --model-id <model-id> \
  --test-train \
  --clients \
  --num-clients <num-clients> \
  --start-client-index <start-client-index>
```

where:

| Argument               | Description                         |
| ---------------------- | ----------------------------------- |
| `--seed`               | Random seed for shuffling           |
| `--model-id`           | Creates model directory             |
| `--test-train`         | Creates dataset directory           |
| `--clients`            | Enables client dataset distribution |
| `--num-clients`        | Number of participating clients     |
| `--start-client-index` | Starting wallet index               |

Example:

```bash
dincli system dataset distribute-mnist \
  --seed 42 \
  --model-id 0 \
  --test-train \
  --clients \
  --num-clients 9 \
  --start-client-index 0
```

### Account Indexing Requirement

Ensure sufficient private keys in `.env`.

#### Formal Requirement

```
MAX_INDEX ≥ start-client-index + num-clients - 1
```

#### Interpretation

* Clients are assigned sequentially and inclusively
* Total keys required = `num-clients`

#### Example

If:

* `start-client-index = 2`
* `num-clients = 9`

Then:

```
ETH_PRIVATE_KEY_2 → ETH_PRIVATE_KEY_10
```

## 📂 Dataset Requirements

Ensure your dataset is located at:

```
<CACHE_DIR>/sepolia_op_devnet/model_0/dataset/clients/<account_address>/data.pt
```

Find your cache directory:

```bash
dincli system get-cache-dir
```

## Training Process

### Step 1: Explore Model

```bash
dincli task explore 0
```

### Step 2: Check Global Iteration State

```bash
dincli task gi show-state 0
```

### Step 3: Submit Local Model (if state = `LMSstarted`)

```bash
# Register wallet (saved as 'default', the active fallback)
dincli system register-wallet --account 0

# Check ETH balance
dincli system --eth-balance

# Train a local model (nothing is sent on-chain)
dincli client train-lms 0

# Upload the trained model and submit it
dincli client submit-lm 0

# Show submitted models
dincli client lms show-models 0
```

### Step 4: Client pool share at launch

Data owners (clients) receive no share of the GI pool at launch, so there is no client claim step.

---

# 🧠 Final Notes

* Always verify the Global Iteration State before taking action
* Use multiple accounts strategically if desired
* Stay active in community channels for protocol updates and troubleshooting assistance

---

> 🚀 You are now ready to participate in **Model_0** and contribute to decentralized AI on the InfiniteZero Network.
