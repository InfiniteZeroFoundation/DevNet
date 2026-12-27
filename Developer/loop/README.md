# Testnet loop

An experiment, on its own branch, to move DevNet toward the public testnet in small, proven pieces. **Nothing here is merged, and nothing merges by itself.** Each piece sits on its own `loop/...` branch for the team to review, change or throw away under the usual rules in [`MAINTAINING.md`](../MAINTAINING.md).

- [`PROMPT.md`](PROMPT.md): exactly what the loop is told to do, and what it may never do
- [`QUEUE.md`](QUEUE.md): the pieces, in order, and where each one stands
- [`LOG.md`](LOG.md): what happened each session, including what failed
- `workings/`: for each piece, the story, every round, the raw evidence and the open questions
- `setup.sh` and `gates.sh`: build and check everything on a clean Linux machine

**What decides.** The white paper decides what gets built. Projects such as Optimism, EigenLayer, OpenZeppelin and Ethereum are used only to judge how well.

**How it works.** One agent proves a problem with a failing test. Another fixes it. Separate critics, who never see the builder's notes, try to break the fix. It repeats until two fresh attackers in a row find nothing, or it stops and says what's in the way.

**When it pauses.** It stops before it changes any contract, and at the end of every step, and waits for people.

**What it can't tell us.** Passing here means the listed tests and attacks failed to break it on a local chain. It doesn't replace the team's review, an outside audit, or a rehearsal with real people on a real test network.
