# Governance

How decisions are made in InfiniteZero, who makes them today, and how that is meant to change. This page is a map: the detailed rules live in the documents it links to.

## Principles

- **Built in the open.** Code, designs, proposals and decisions are public, in this repository, its [Discussions](https://github.com/InfiniteZeroFoundation/DevNet/discussions) and the [IZPs](https://github.com/InfiniteZeroFoundation/IZPs).
- **Rough consensus, not coin voting.** Holding tokens gives no say over protocol rules ([IZP process](https://github.com/InfiniteZeroFoundation/IZPs#how-decisions-are-made)).
- **Nobody approves their own work.** Every change is reviewed and merged by a peer ([MAINTAINING.md](Developer/MAINTAINING.md)).
- **Exit is always possible.** Everything is Apache-2.0 licensed ([LICENSE](LICENSE)); anyone can fork.

## Who decides what, today

| Decision | How it's made | Where it's recorded |
| :--- | :--- | :--- |
| Protocol rules (Core, Interface, Economics) | An InfiniteZero Protocol Proposal (IZP), agreed by rough consensus after a Last Call | [IZPs repository](https://github.com/InfiniteZeroFoundation/IZPs) |
| Mechanism design (slashing, tokenomics, fees, scoring) during DevNet | Approved by @umeradl, decided with @abrahamnash. For Umer's own mechanism PRs (from `umermjd11`), @abrahamnash gives the sign-off instead, because @umeradl can't approve his own work, and a peer still approves the PR | The issue or PR ([mechanism sign-off](Developer/MAINTAINING.md#mechanism-sign-off)) |
| Code changes to `develop` | One approving review from someone other than the author; a second sign-off for `foundry/src/**` | The PR ([MAINTAINING.md](Developer/MAINTAINING.md)) |
| Cutting a release (pushing a `v*` tag) | @umeradl only, as in [what stays with Umer](Developer/MAINTAINING.md#6-what-stays-with-umer). The release workflow checks who pushed the tag and publishes nothing for anyone else | [Release workflow](.github/workflows/release-notes.yml) |
| Maintenance process | Proposed in a Discussion, then a PR to `Developer/MAINTAINING.md` | [MAINTAINING.md](Developer/MAINTAINING.md) |
| How the project is governed and funded (process, treasury, the Foundation) | A **Meta** IZP | [IZPs repository](https://github.com/InfiniteZeroFoundation/IZPs) |
| Conduct | The Code of Conduct, enforced by the people it names | [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) |
| Security reports | Handled privately, then disclosed when fixed | [Security policy](https://github.com/InfiniteZeroFoundation/.github/blob/main/SECURITY.md) |

## Roles

- **Contributors**: anyone who opens an issue, comments, reviews or sends a pull request. No permission needed.
- **Maintainers**: contributors with Write access who review, merge and triage. They are listed at the top of [MAINTAINING.md](Developer/MAINTAINING.md). A contributor becomes a maintainer after a sustained record of reviewed contributions, on the proposal of an existing maintainer and with no objection from the others.
- **Admin**: @umeradl holds repository administration (rulesets, settings, emergency pushes).
- **Founder**: @abrahamnash leads product direction, partnerships and funding, and decides mechanism questions with the admin.
- **IZP editors**: check that a proposal is complete and follows the process; they don't judge whether it is a good idea.

## Funding and money

Funding is public. Grants received, funding channels and what the project is asking for are listed in the organisation's [`funding.json`](https://github.com/InfiniteZeroFoundation/.github/blob/main/funding.json) and summarised in [IMPACT.md](IMPACT.md). The InfiniteZero Foundation is in formation as a legal entity; the choice of entity, and how its treasury is governed, will be settled through a Meta IZP.

## How this changes

Today, governance is maintainer-led because the network is an experimental DevNet. The roadmap moves toward wider, on-chain community governance after mainnet ([README](README.md)). Any change to this page needs a pull request reviewed like any other, and changes to who decides what need a Meta IZP.
