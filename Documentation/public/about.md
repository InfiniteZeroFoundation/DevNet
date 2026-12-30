# About InfiniteZero

*Why we're building InfiniteZero, and how the project works. For what exists today, see the [status on the organisation page](https://github.com/InfiniteZeroFoundation) and the [roadmap](../../Developer/ROADMAP.md).*

## Why it matters

Most of the world's useful data sits at the edge: on phones, in clinics, on farms and in sensors. Today, using it means moving it to someone else's servers and trusting whoever runs them. Even federated learning usually relies on one central coordinator.

InfiniteZero puts that coordination in an open protocol, so a model can learn from data it never sees, and people can contribute without giving their data away.

| Where this could help | |
| :--- | :--- |
| **Health** | Models that learn from patients everywhere, not only those who can pay for premium care |
| **Agriculture** | AI that learns from farmers in every climate |
| **Education** | Tools that improve from students everywhere, not only in well-funded schools |
| **Energy** | Grids and devices that learn from every home and region |
| **Devices and robotics** | Machines that train together without handing control to a central operator |

These are directions, not results: today, one MNIST image model runs end to end on the test network.

We think AI that reflects all of humanity may need to be built with all of humanity. InfiniteZero is one open way to find out.

## How we work

- **Open source.** The code is Apache-2.0 and built in public.
- **Decided in the open.** Proposals, decisions and call summaries live in [issues](https://github.com/InfiniteZeroFoundation/DevNet/issues) and [discussions](https://github.com/InfiniteZeroFoundation/DevNet/discussions).
- **Anyone can pick up an open issue.** You don't need permission to start; the [contributing guide](../../Developer/CONTRIBUTING.md) explains how.
- **Governance grows with the network.** The core team sets protocol parameters during testing; on-chain governance is planned after mainnet.
- **Decentralisation guides token decisions.** That means open rules, measured contribution rather than privileged access, and care to avoid concentrating wealth or control. We make no commitment to a method, amount or date.

## The parts of the project

| Part | What it is | Where |
| :--- | :--- | :--- |
| **Protocol** | Smart contracts that run each round, hold stakes and record results | [`foundry/`](../../foundry) |
| **Network** | DevNet, the test network on Optimism Sepolia | [Getting started](https://github.com/InfiniteZeroFoundation/DevNet/blob/main/Documentation/GettingStarted.md) |
| **Tools** | `dincli` (command line) and `dind` (node daemon) | [Documentation](../README.md) |
| **Research** | The white paper and open design notes | [White paper](https://github.com/InfiniteZeroFoundation/White-Paper) · [Design notes](../../Developer/design) |
| **Proposals** | How changes to the protocol are put forward | [Issues](https://github.com/InfiniteZeroFoundation/DevNet/issues) · [Discussions](https://github.com/InfiniteZeroFoundation/DevNet/discussions) · [DPP](https://github.com/InfiniteZeroFoundation/DIN-Protocol-Proposals-DPP) |
