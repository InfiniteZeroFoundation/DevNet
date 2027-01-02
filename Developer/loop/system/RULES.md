# Rules that must always hold

The living test ([`foundry/test/system/`](../../../foundry/test/system)) plays the whole network at random. The pots of money and stake, places and issuance are checked after every move; each person's stake when penalties are handed out and in between; the other rules when their step is played. Cases the game rarely reaches are played by hand in `RareCases.t.sol`. When a rule breaks, the message nearly always starts with its number. The latest results and how they were reached: [`workings/154-living-test`](../workings/154-living-test/story.md).

- `holds`: tested in every session of the loop (`gates.sh`)
- `holds, except`: tested the same way, and today's code breaks it in the cases listed under Broken
- `broken`: fails on today's code
- `mapped`: not tested here yet

```bash
cd foundry
forge test --match-path 'test/system/*' --no-match-contract KnownBroken     # the rules that hold
forge test --match-path 'test/system/*' --match-contract KnownBroken        # the broken ones: every test here should fail
bash ../Developer/loop/system/check-known-broken.sh                         # do they still fail, each under its own issue number?
forge test --match-path 'test/system/*' --match-test mostRounds -vv         # what happened, counted
```

A finding that could be misused isn't listed here. It goes to Abraham first.

A new machine needs `bash Developer/loop/setup.sh` first. A failing random game prints its seed; add `--fuzz-seed <seed>` to play it again. **Before these files go to `develop`:** its checks run every test, so `KnownBroken` has to be left out there, or they turn red.

**In the game:** all seven shared contracts, two models at a time (five at most), 23 validators, 8 people with data, one model owner and the representative. Validators are honest, missing, copying, cheating or sloppy, and join and leave when they like. The model owner sometimes goes silent, and sometimes answers a test-data challenge falsely.

**Words:** a *batch* is a group of people drawn for one job: three in today's code. A *seat* is a place in a batch. The *final batch* (T2) joins the other batches' results into the new model. *Places* count the rounds a validator is signed up for. *Jail* is a week without work. A round is *settled* when its money is shared out. A *bond* is money put down with a challenge, lost if the challenge is wrong. A *recount* is three new people computing a challenged result again. The *pass mark* is the lowest score that gets an update into the model, if two of its three auditors also vote for it. *Issuance* is new INZ made for rounds, on a schedule.

These rules describe **today's code**. The main places where the white paper says something else are under "Where the code and the paper differ".

## What holds

| # | Rule | From | Status and limits |
|---|---|---|---|
| R1 | **Money adds up.** INZ (DIN in the code) and ETH in equals out plus what is held, contract by contract. A bond is returned or forfeited, and only once | `MECHANISM_DESIGN.md` 4, 5, 8 | `holds, except` #181: if a challenge to a result is never ruled on, or can't be upheld because too few people are left to recount, its bond stays locked. Payments out of the treasury, and the fees for closed models and changed papers, are played by hand only. Nobody changes fees, splits or the token address in mid-game |
| R2 | **Stake is accounted for.** The stake pot is what people put in, minus penalties. Anyone can ask to leave, waits seven days, and gets back all that is left. Only people with enough live stake, not leaving and not in jail, may work | Paper 5.1 rule 1; `MECHANISM_DESIGN.md` 3 | `holds`. Bans by the representative, which freeze a person's stake, are played by hand only: outside a round, and once inside one (#470) |
| R3 | **Honest work isn't punished.** Someone who did their job truthfully keeps their stake, when at least two of the three people in the batch are honest and answer | Paper 6 | `holds, except` #181 and #441. Outside that limit: #433, #194. Honest scores here differ by at most 3 points, so it says nothing about honest people who really disagree. The owner always rules truthfully on challenged results here (#181 is about that trust). Honest people who can't work when their turn comes do pay; see question 1 |
| R4 | **Penalties follow the rules.** Only people drawn for a job lose stake, for a listed reason, by the set amount, or all they have left if that is less. Half is burned, half goes to the treasury | `MECHANISM_DESIGN.md` 4 | `holds, except` #434, #439. The penalty for a score far from the middle is off by default; the test switches it on for every second model. Its amount follows the code, not the design (difference 7) |
| R5 | **Rounds move on.** If enough people do their jobs, every step works, and the round ends with a model | Paper 5.1 steps 1 to 11, 9.2 | `holds, except` #222, #440, #431, #470, #402. The game has 23 validators and 8 people with data, far too few to reach #402. If a round stops for a reason not listed under Broken, the test fails |
| R6 | **The honest answer wins** when most of a batch is honest and answers. The score is the middle one, only updates that pass are combined, and the result most people opened stands | Paper 5.1 steps 6 to 9, 6 | `holds`. Outside that limit: #194, a false result two cheats agreed on stays, even once proven. Files are stand-ins; nothing is really trained |
| R7 | **Nobody is paid twice**, or without having answered. In a finished round everyone can collect their exact share, and only rounding is left | `MECHANISM_DESIGN.md` 5 | `holds`. A stuck round pays nobody (#222). Someone whose answer was false still gets a share, as decided in #309 |
| R8 | **Places are given back**, once, when the owner releases them after the round | `MECHANISM_DESIGN.md` 3 | `holds, except` #222, #440, #470: after a stuck round, or with an owner who never does it, they stay taken |
| R9 | **Jobs are separate and drawn.** No address is auditor and aggregator in one round, sits in two seats, or gets in without stake. Each draw comes from the block announced for it, and people's seats follow the draw. Every update that has a place is used once | Paper, Roles and terms; 5.1 rules 1 and 3, steps 4 and 7 | `holds, except` #432 and #466. Updates, seats and recount groups are compared with the draw. When someone has left, only who may sit is checked, not the exact seat. Doesn't test how random the draw is, or two people sending the same file, or an auditor scoring their own update (#410) |
| R10 | **Answers are sealed, and everyone waits their turn.** Nobody can change, copy, repeat or add an answer late, act outside a phase, or use another's powers. Unpaid or stopped models can't start a round | Paper 5.1 steps 1, 6, 8 and 9, 6, 8.2 | `holds`. Everything only an owner or another contract may do is tried by three kinds of stranger, but not upgrades. The owner tries all 22 of their phase steps out of order, and setting the model up a second time. Work for the round before or after is tried for every function that belongs to one round (scores: only the one before). `DinFairLaunchDistributor`, which the deploy script doesn't set up, isn't tried |
| R11 | **People with data stake nothing.** They need no INZ, and each address sends one update a round | Paper 3.2.4 | `holds`. They still pay the chain's own fee (#416) |
| R12 | **Issuance follows its schedule**, once a round, falls, and stops at the end. Only approved, running models get it | `MECHANISM_DESIGN.md` 7 | `holds, except` #238. The paper's schedule is a different one; see below. In the game, periods are shorter and only the next round is paid for; longer periods are played by hand |

## Broken

Each has a test in `KnownBroken.t.sol` that fails today. These have only a count in `mostRounds`: too few aggregators sign up, or are still able to work at the draw (one count, often zero); too few auditors still able to work at the draw (counted with too few sign-ups); updates without two scores; enough updates, but too few that pass; and too few people left for a recount (often zero). The first test in that file plays the same round with everyone present, and passes.

| Rule | What breaks it | Issue |
|---|---|---|
| R5, R8 | Two of three people in a batch don't answer. Or in the final batch. Or the model owner disappears. Or too few auditors or aggregators sign up. A year later, the round still can't end. Or too few are still able to work when seats are drawn: then it waits until enough come back, which may be never. (The issue is about silent batches; the way out is the same) | #222 |
| R5, R8 | Fewer than three updates are accepted: none, one or two came in, or the others didn't pass. Everyone may have done their job, and the round freezes. The same if no update gets two scores | #440 |
| R5, R8 | The representative bans someone who has a seat, and that person's next miss should put them in jail. The jail is refused for someone banned, and with it every penalty of that step. The round waits until the ban is lifted | #470 |
| R5 | Too many people take part. Drawing who scores what asks for more gas than one transaction may have: with 300 auditors from 125 updates, with 135 auditors from 134. Everyone may be honest and present. The round waits until enough auditors leave. Applying penalties can hit the same limit, in the worst case from 92 updates. All the numbers: [gas-per-transaction.md](../../design/gas-per-transaction.md) | #402 |
| R5 | Too few aggregators for all the batches and the final one: three aggregators for three updates, or fewer than twelve for eight. The round finishes and pays out, without a model. In the 60 counted games, about one finished round in eight | #431 |
| R3 | One cheat, one honest person and one missing, and the cheat's seat comes first. The false result stands and the honest person loses their stake. (The paper's own tie rule leads here, 5.1 step 8. **Needs a decision first**) | #433 |
| R1 | Someone challenges a result, and the owner never rules on it. Nobody else can close the challenge, so the bond stays locked | #181 |
| R3, R6 | Two cheats outvote an honest person. The false result is later proven. The honest person isn't made whole, and the false result stays in the model, whoever agreed on it. (The paper has an upheld result worked out again, 5.1 rule 4. It says nothing about giving stake back: that **needs a decision first**) | #194 |
| R3 | A challenge is upheld and three people are drawn to recompute. The contract gives them no way to answer. The owner stays silent, and all three pay | #181 |
| R3 | An auditor challenges the test data, and the challenge is upheld. They are still punished for not scoring | #441 |
| R4 | Any authorized contract takes stake from someone who never joined its model | #434 |
| R4 | A result is proven false. It should cost the whole stake (decided), and costs the minimum. **Not before #181 and #405:** today the model owner's word is the only proof, and honest files must come out the same on different machines. The issue also names #434 | #439 |
| R9 | Four updates are accepted. One is left out of the model, and nobody is told | #432 |
| R9 | Seven updates come in. Two batches take six. Nobody ever scores the seventh, and nobody is told. With too few auditors, more are left out | #466 |
| R12 | A passer-by spends a model's whole issuance on rounds that will never happen | #238 |

## Mapped

| What | Who does what, and where trust and money move | If it fails | What it would take to test |
|---|---|---|---|
| Raw data stays with its holder | The person's own device trains; only an update leaves it. The model's code should run cut off from the network and from wallet keys (paper 2.1, 5.1) | The promise the whole design rests on is broken | A test of the client itself, with hostile training code (#404) |
| Anyone can bring a model | A model owner registers under public rules; the representative approves (paper 2.1, 8.2) | One account decides which models may run, as it does today | People's process (#185, #434) |
| Real training on real devices | A person's device trains on their own data | Slow, uneven or missing updates; the round has too few (#440) | Rounds with real devices (paper 9.5) |
| The same file from different machines | Aggregators compute the same average; a different file costs stake (paper 5.1 step 8, 9.1) | Honest people pay for rounding | Many kinds of hardware (#405, PR #430) |
| Fair scores | The model owner's test data decides what counts as good | Unusual but honest updates are turned away | Real, uneven data (#406, #455) |
| Auditors who guess | The middle score hides a likely guess | Paid for no work | Planted updates with known scores (#458) |
| Opening and closing phases on time | The model owner opens and closes each phase. The paper names this as trust that remains (6) | A round waits, or stops (#222) | The way out after a timeout, once it is built ([`gi-abort.md`](../../design/gi-abort.md)) |
| Files that stay reachable | Someone keeps every file on IPFS until the round is over | Auditors can't score, and pay for it (#401) | A full round on a local machine with files taken away |
| Privacy of updates | Updates are to be sealed to the round's validators. Today they are open (#393). Even sealed, those validators can read them, so it's no guarantee of privacy (paper, Table 3) | Others can read an update | Built first (#394) |
| Bans during a round, and upgrades | One account can ban people and replace the shared contracts | Everything depends on it | Can be played here. One case is (#470); other bans, and upgrades, aren't yet |

## Where the code and the paper differ

**Decided, not built yet**

1. **Pay for validators.** The paper (8.1, 5.1 step 1): a fee in the chain's own currency, and issuance added to stake. The code: one pot in INZ (#340, #424). The code also gives 5% of each pot to the treasury; whether the treasury gets a part of fees is open (#454).
2. **Pay for people with data.** The paper (3.4.2, 5.1 rule 7): optional, in a stablecoin, never in INZ. The code's starting setting gives them 60% of the pot, issuance included (#283).
3. **Issuance.** The paper (8.1): a fixed amount per period for the whole network, whatever the number of models. The code: an amount per model and per round, which stops after a set number of rounds (#425).
4. **A proven false result.** The paper (8.1): the whole stake, and removal, if it is false "and not merely rounded differently". The code: the minimum stake (#439).
5. **A round that stops.** The paper (9.2) asks for a way out. Decided on #222: after a timeout, anyone may stop the round, payers get their money back, places can be given back, and people who didn't open their answer still pay. The design, [`gi-abort.md`](../../design/gi-abort.md), sets 3 days to begin with, burns issuance, and takes any test-data penalty off first. The code has none of it.
6. **Challengers who win** should also get a fixed reward (`MECHANISM_DESIGN.md` 4). In the code they get their bond back and nothing more. Where the money comes from is open (#43).

**Differs, or isn't settled**

7. **Scores far from the middle** are penalized in the paper (5.1 step 6), which calls this what holds auditors to honest work. In the code it is off until the limit has been measured (#38, #458). When on, it costs the whole minimum stake at once; `MECHANISM_DESIGN.md` 4 says a part first, and all of it on repeat.
8. **A false aggregate** is, in the paper (8.1), shown by a fresh group's recomputation. In the code the model owner's word is enough. The paper itself has the owner settle these challenges (5.1 rule 4) and leaves open whether fresh validators should (9.1). A plan in two stages is on #181.
9. **The last round** is announced and scored on all the test data held back for it in the paper (5.1 rule 5, 5.2 step 3). The code has none (#443).
10. **A silent owner in a test-data challenge** is penalized in the paper (5.1 rule 4). In the code nothing is taken if the round is settled before the time to answer runs out. The living test counts how often a challenge is upheld with nothing taken. When something is taken, it comes out of the pot meant for the people who did the work (#441).
11. **False answers** are still paid in the code (decided, #309). The paper pays the validators "who did the work".
12. **Updates are open today** (#393). The paper has them encrypted by default (3.2.4, 5.1 step 3).
13. **Batches of three.** The paper (9.1) leaves the size of a batch open, and warns that three is small. Rules R3 and R6 depend on it.
14. **Bans.** The code lets the representative ban anyone who stakes. The paper's list of what the representative can do (Roles and terms, 8.2) doesn't name it.
15. **Buying INZ.** On the test network, anyone can buy INZ with the chain's currency. The paper (8.1) sets no terms for getting INZ.
16. **Batches of different sizes.** The paper (3.2.1) counts a batch by its number of updates when results are joined. The example service takes a plain average (#432).

**Questions for people**

1. Should someone pay for a missed duty they couldn't help, such as a power cut, a delayed transaction, a file nobody can fetch (#401), or a penalty from another model that left them with too little stake? Today they do.
2. Should a round be allowed to settle while a test-data challenge is still open?
3. When no two answers match, should anyone lose stake? The paper's rules say yes (#433). And should an honest person get their stake back once the result that outvoted them is proven false (#194)?
4. Should honest people's pay shrink when the model owner loses a test-data challenge (#441)?
5. When the model owner causes a round to stop after validators have worked, should those validators get part of the fee (`gi-abort.md` 2.3, #340)? The policy for stopping a round is decided (#222). The final timeout is still to be set (#155), and the design isn't recorded in `MECHANISM_DESIGN.md` yet.
6. A round with too few accepted updates should end cleanly and carry on from the last good model (paper 9.2). Does it close normally or count as stopped, and who gets the aggregators' share (#440)?
