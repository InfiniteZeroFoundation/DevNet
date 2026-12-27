# Testnet loop

An experiment, on its own branch, to move DevNet toward the public testnet in small, proven pieces. **Nothing here is merged, and nothing merges by itself.** Each piece sits on its own `loop/...` branch for the team to review, change or throw away under the usual rules in [`MAINTAINING.md`](../MAINTAINING.md).

- [`PROMPT.md`](PROMPT.md): exactly what the loop is told to do, and what it may never do
- [`QUEUE.md`](QUEUE.md): the pieces, in order, and where each one stands
- [`LOG.md`](LOG.md): what happened each session, including what failed
- `workings/`: for each piece, the story, every round, and the raw evidence
- `setup.sh` and `gates.sh`: build and check everything on a clean Linux machine

**What decides.** The white paper decides what gets built. We look at projects such as Optimism, EigenLayer, OpenZeppelin and Ethereum for how carefully they work: clear rules, honest limits, tests of failure, and evidence that others can rerun. We don't copy their designs or code.

**How it works.** One agent proves a problem with a failing test. Another fixes it. Separate critics, who never see the builder's notes, try to break the fix. It repeats until two fresh attackers in a row find nothing, or it says what's in the way and moves on.

**How it sees the whole system.** A living test plays the whole network every night, with honest, missing and cheating players in random order, and checks rules that must always hold. [`system/RULES.md`](system/RULES.md) lists each rule: whether it holds, is broken, or can only be mapped for now.

**What it raises.** Real problems and decisions go to GitHub issues, separate from the code, at most three a night.

**When it pauses.** It won't change a contract until the first pause is cleared, and each step needs a yes. While it waits, it keeps testing.

**What it can't tell us.** Passing here means the listed tests and attacks failed to break it on a local chain. It doesn't replace the team's review, an outside audit, or a rehearsal with real people on a real test network.
