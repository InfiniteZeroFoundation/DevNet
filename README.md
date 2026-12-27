# InfiniteZero Network — DevNet

> [!IMPORTANT]
> **You're on `develop`, the development branch.** It holds the next version of the protocol (DevNet 2.0, not deployed yet) and is where all contributions go.
>
> **Want to use the live DevNet?** DevNet 1.0 on Optimism Sepolia runs the code on [`main`](https://github.com/InfiniteZeroFoundation/DevNet/tree/main). Start with its [README](https://github.com/InfiniteZeroFoundation/DevNet/blob/main/README.md) and [Getting Started guide](https://github.com/InfiniteZeroFoundation/DevNet/blob/main/Documentation/GettingStarted.md), and install [dincli 0.2.0](https://github.com/InfiniteZeroFoundation/DevNet/releases/tag/v0.2.0).

<div align="center">

[![CI](https://github.com/InfiniteZeroFoundation/DevNet/actions/workflows/ci.yml/badge.svg?branch=develop)](https://github.com/InfiniteZeroFoundation/DevNet/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-brightgreen?style=flat)](LICENSE)
[![Good first issues](https://img.shields.io/github/issues/InfiniteZeroFoundation/DevNet/good%20first%20issue?label=good%20first%20issues&color=7057ff)](https://github.com/InfiniteZeroFoundation/DevNet/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22)
[![Telegram](https://img.shields.io/badge/chat-Telegram-26A5E4?style=flat&logo=telegram&logoColor=white)](https://t.me/+h46VS3AnO384ZGI8)
![Built on Ethereum](https://img.shields.io/badge/Built%20on-Ethereum-3C3C3D?style=flat&logo=ethereum&logoColor=white)
![Founded at Oxford](https://img.shields.io/badge/Founded%20at-University%20of%20Oxford-002147?style=flat)

</div>

> **Bring AI to the data, not the data to AI.**
>
> An open-source network where people train AI together, each using their own data. Nobody has to hand it over.

---

## What is this?

InfiniteZero is an open protocol for training AI together, with each person's data staying on their own device. Participants train models on their own devices with federated learning and share **model updates, not raw data**. Smart contracts on a public blockchain coordinate each training round, check the work, and settle the GI pool for participating validators. Ethereum is where we're starting, on its Optimism network. The aim is to work with any public chain that no single party controls.

This repository is the **DevNet**: the smart contracts, the `dincli` command-line tool, the reference model services, and the documentation for everyone building on or running the network.

The protocol was previously called DIN (Decentralized Intelligence Network). You'll still see that name in the code, for example in `dincli`, until the rename to InfiniteZero ([#281](https://github.com/InfiniteZeroFoundation/DevNet/issues/281)) is complete.

**Where we are today**

- **DevNet 1.0 is live and experimental**, on the Optimism Sepolia test network, using test ETH. It runs the code on [`main`](https://github.com/InfiniteZeroFoundation/DevNet/tree/main). Validator nodes run 24/7 from Japan to Canada. Expect bugs, changes and resets.
- **DevNet 2.0 is next.** This `develop` branch holds it: commit-reveal scoring, GI pool settlement, fee routing and issuance, on upgradeable contracts. It isn't deployed yet.
- **Two example models:** MNIST is the reference model. A [Fashion-MNIST CNN](Documentation/public/guides/fashion-mnist-cnn.md) has also completed a full local test round, with some workarounds. Other model types are supported by design but not yet tested.
- **Next:** an invite-only cohort of about ten validators, then a public testnet, then mainnet.
- **Token distribution:** eligibility and amounts are not set. Decisions are guided by decentralisation: open rules, measured contribution rather than privileged access, and care to avoid concentrating wealth or control. We make no commitment to a method, amount or date.
- **Privacy:** raw data stays on devices, but model updates are public today. Encryption is being designed. Optional differential-privacy settings exist, but they are experimental, off by default and give no formal guarantee.
- **Governance:** decisions are made in the open today; on-chain community governance is planned after mainnet.

---

## Start here

| You want to… | Go to |
| :--- | :--- |
| **Run a node or join a training round on the live DevNet 1.0** | [Getting Started guide on `main`](https://github.com/InfiniteZeroFoundation/DevNet/blob/main/Documentation/GettingStarted.md) and [dincli 0.2.0](https://github.com/InfiniteZeroFoundation/DevNet/releases/tag/v0.2.0) |
| **Try the DevNet 2.0 code on `develop`** | [Getting started](Documentation/public/getting-started.md) · [Setup guide](Documentation/public/setup.md) · [Live round runbook](Documentation/public/guides/live-round-runbook.md) |
| **Train your own model on the network** | [What can I train?](Documentation/public/what-can-be-trained.md) |
| **Evaluate InfiniteZero for your community or organisation** | [Partner introduction](Documentation/public/partner-introduction.md) |
| **Contribute code, docs, research or translations** | [Good first issues](https://github.com/InfiniteZeroFoundation/DevNet/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22) · [Contributing guide](Developer/CONTRIBUTING.md) · [Roadmap](Developer/ROADMAP.md) |

All documentation: [`Documentation/`](Documentation/README.md)

---

## What's in this repository

| Folder | Contents |
| :--- | :--- |
| `foundry/` | Solidity smart contracts (staking, slashing, GI pool distribution, issuance, fair-launch distribution) and their test suite |
| `dincli/` | The `dincli` command-line tool used by validators, clients and model owners, its Python SDK (`sdk/`) and the `dind` daemon (`dind/`) |
| `cache_model_0/` | The reference MNIST model and its training, auditing and aggregation services |
| `cache_model_1/` | A second example model, a Fashion-MNIST CNN |
| `subgraph/`, `indexer-nest/` | Indexing for on-chain protocol events (`indexer-nest/` is a comparison spike) |
| `hardhat/` | Secondary Solidity toolchain, alongside Foundry |
| `scripts/`, `tests/` | Helper scripts, including the preflight check, and the Python test suite |
| `Documentation/` | What exists today: `public/` for participants, `technical/` for code readers and auditors |
| `Developer/` | Plans, designs, tasks and process docs, including the [roadmap](Developer/ROADMAP.md) and [backlog](Developer/BACK_LOG.md) |

Since October 2026, every change to `develop` needs an approving review from someone other than its author ([MAINTAINING.md](Developer/MAINTAINING.md)), and CI runs the Solidity test suite and the Python unit tests on every push.

---

## Contributing

The network is open and experimental. We work on the `develop` branch, and no contribution is too small: documentation, testing, tooling, smart contracts, privacy research and translations all matter.

1. Pick a [good first issue](https://github.com/InfiniteZeroFoundation/DevNet/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22) or a [help wanted](https://github.com/InfiniteZeroFoundation/DevNet/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22help%20wanted%22) issue, and comment to claim it.
2. Read the [contributing guide](Developer/CONTRIBUTING.md) and [development setup](Developer/DEVELOPMENT_SETUP.md).
3. Branch off `develop` and open your pull request against `develop`.

Questions? Ask in [Telegram](https://t.me/+h46VS3AnO384ZGI8) or [say hello in Discussions](https://github.com/InfiniteZeroFoundation/DevNet/discussions/92).

Found a security issue? Please don't open a public issue. See our [security policy](https://github.com/InfiniteZeroFoundation/.github/blob/main/SECURITY.md).

---

## Learn more and support the work

- 📄 [White Paper](https://github.com/InfiniteZeroFoundation/White-Paper)
- 📊 [Impact and traction](IMPACT.md)
- ❤️ [Support the network on Giveth](https://giveth.io/project/infinitezero-network)
- ✉️ [Partnerships and grants](mailto:abrahamnash@protonmail.com)

If you use this software in research, please cite it using the **"Cite this repository"** button on the right.

---

<div align="center">

*InfiniteZero Foundation — open AI infrastructure, built by everyone, for everyone.*\
*Open protocol · Built in the open · Apache-2.0 · © 2026*

</div>
