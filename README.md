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

> The internet gave everyone a voice.\
> Open source gave everyone a tool.\
> Yet AI learns from only a fraction of the world's data.
>
> **InfiniteZero lets AI learn from the rest — where it lives, for everyone.**

---

## What is this?

InfiniteZero is an open protocol for training shared AI models on data where it lives. Participants train models on their own devices with federated learning and share **model updates, not raw data**. Smart contracts on Ethereum coordinate each training round, check the work, and settle the GI pool for participating validators.

This repository is the **DevNet**: the smart contracts, the `dincli` command-line tool, the reference model services, and the documentation for everyone building on or running the network.

The protocol was previously called DIN (Decentralized Intelligence Network). You'll still see that name in the code, for example in `dincli`, until the rename to InfiniteZero ([#281](https://github.com/InfiniteZeroFoundation/DevNet/issues/281)) is complete.

**Where we are today**

- **DevNet 1.0 is live and experimental**, on the Optimism Sepolia test network, using test ETH. It runs the code on [`main`](https://github.com/InfiniteZeroFoundation/DevNet/tree/main). Validator nodes run 24/7 from Japan to Canada. Expect bugs, changes and resets.
- **DevNet 2.0 is next.** This `develop` branch holds it: commit-reveal scoring, GI pool settlement, fee routing and issuance, on upgradeable contracts. It isn't deployed yet.
- **One tested example so far:** an MNIST image model runs end to end. Other model types are supported by design but not yet tested.
- **Next:** a public testnet, then mainnet with a fully decentralised fair launch, with no ICO and no VC allocation.
- **Privacy:** raw data stays on devices. Optional differential-privacy settings exist but are off by default and still being strengthened, so we make no formal privacy guarantee yet.
- **Governance:** decisions are made in the open today; on-chain community governance is planned after mainnet.

---

## Start here

| You want to… | Go to |
| :--- | :--- |
| **Run a node or join a training round on the live DevNet 1.0** | [Getting Started guide on `main`](https://github.com/InfiniteZeroFoundation/DevNet/blob/main/Documentation/GettingStarted.md) and [dincli 0.2.0](https://github.com/InfiniteZeroFoundation/DevNet/releases/tag/v0.2.0) |
| **Try the DevNet 2.0 code on `develop`** | [Getting started](Documentation/public/getting-started.md) · [Setup guide](Documentation/public/setup.md) |
| **Train your own model on the network** | [What can I train?](Documentation/public/what-can-be-trained.md) |
| **Work with DevNet from an AI assistant** | [Use DevNet from AI assistants](#use-devnet-from-ai-assistants) (community MCP server [`din-agent`](https://github.com/umermjd11/din-agent)) |
| **Evaluate InfiniteZero for your community or organisation** | [Partner introduction](Documentation/public/partner-introduction.md) |
| **Contribute code, docs, research or translations** | [Good first issues](https://github.com/InfiniteZeroFoundation/DevNet/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22) · [Contributing guide](Developer/CONTRIBUTING.md) · [Roadmap](Developer/ROADMAP.md) |

All documentation: [`Documentation/`](Documentation/README.md)

---

## What's in this repository

| Folder | Contents |
| :--- | :--- |
| `foundry/` | Solidity smart contracts (staking, slashing, GI pool distribution, issuance, fair-launch distribution) and their test suite |
| `dincli/` | The `dincli` command-line tool used by validators, clients and model owners |
| `cache_model_0/` | The reference MNIST model and its training, auditing and aggregation services |
| `Documentation/` | What exists today: `public/` for participants, `technical/` for code readers and auditors |
| `Developer/` | Plans, designs, tasks and process docs, including the [roadmap](Developer/ROADMAP.md) and [backlog](Developer/BACK_LOG.md) |

Since October 2026, every change to `develop` needs an approving review from someone other than its author ([MAINTAINING.md](Developer/MAINTAINING.md)), and CI runs the Solidity test suite and the Python unit tests on every push.

---

## Use DevNet from AI assistants

[`din-agent`](https://github.com/umermjd11/din-agent) is a community-built [MCP](https://modelcontextprotocol.io) server that lets AI assistants such as Claude Code, Claude Desktop, VS Code and Cursor query DevNet in plain language: round state, participants, registered models and contract addresses. It is read-only and early (v0), does not sign transactions or store keys, and reads from the DevNet subgraph and `dincli`. It lives in its own repository, not in this one; issues and pull requests go to [umermjd11/din-agent](https://github.com/umermjd11/din-agent).

Requirements: Python 3.12+, [uv](https://docs.astral.sh/uv/), and `dincli` on your `PATH` (installed from this repository) for the `dincli` tools. To connect it to Claude Code, run:

```bash
claude mcp add din-agent --scope user \
  --env DIN_SUBGRAPH_URL=http://localhost:8000/subgraphs/name/din-protocol \
  --env DIN_SUBGRAPH_NETWORK=sepolia_op_devnet \
  --env DIN_DINCLI_CWD=/path/to/your/din-state \
  -- uvx --from git+https://github.com/umermjd11/din-agent din-agent
```

`DIN_SUBGRAPH_URL` is optional: leave it out if you don't run a subgraph, and din-agent will use `dincli` only. `DIN_DINCLI_CWD` is the folder holding your `dincli` `.env`, the one with your RPC URL. See the [din-agent README](https://github.com/umermjd11/din-agent#readme) for other MCP clients, configuration, and how it handles a stale subgraph or a mismatched deployment.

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