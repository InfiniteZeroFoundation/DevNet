**DOES NOT BLOCK.** No rule changes and no false promises found. I read the files and ran nothing. I couldn't check "about one finished round in eight": the linked story isn't in the folder.

**Findings**

1. **Ban power not flagged as differing from the paper.** R2: "Bans by the representative, which freeze a person's stake". Paper, Roles and 8.2, lists the representative's powers: deploy, upgrade, approve or stop models, authorize contracts. Banning a person at will isn't there; 8.1 allows removal only for proven malice. *Fix:* add it under "Differs, or isn't settled".
2. **Today's batch size reads as the design.** Words: "a *batch* is three people drawn for one job". Paper 9.1 leaves subgroup size open and says a 20% holder controls about 10% of groups of three. R3 and R6 depend on this. *Fix:* "three in today's code; the paper leaves the size open (9.1)", and add it to the differences.
3. **Settled points look open.**
   - #194: "the false result stays in the model… **Needs a decision first**". Only returning stake is undecided. Paper 5.1 rule 4 already has fresh aggregators recompute an upheld result. *Fix:* limit the note to stake, and say that what happens to the false result follows rule 4.
   - Question 6: "Should a round with too few accepted updates close normally". Paper 9.2 says it "should end cleanly and the model carry on from its last good version". *Fix:* cite that; ask only how, and who is paid.
4. **Overclaims test coverage.** "Three cases have only a count in `mostRounds`". There is a fourth: #440's "no update gets two scores" when auditors stay silent. *Fix:* "Four cases", and name it.
5. **Wrong definition.** "The *pass mark* is the lowest score that gets an update into the model". Paper 5.1 step 6 also needs enough auditors to vote it eligible, and the test checks both. *Fix:* add "if enough auditors also vote for it".
6. **Misleading about consent.** Mapped, "Anyone can bring a model": "One account decides who may train". Holders opt in themselves (2.1). The account decides which models run, and already does today. *Fix:* "One account decides which models may run (true today)".
7. **Loose token wording.** "*Issuance* is newly made INZ". The code also mints INZ for ETH, which R1 counts. Paper: issuance follows a schedule, and no terms for acquiring INZ are set (8.1). *Fix:* "new INZ made on the schedule", and list the ETH sale as a difference.

**The seven points**

1. Fine: "only an update leaves it", honestly marked untested.
2. Fine: "People with data stake nothing". See 6.
3. Fine: "Jobs are separate and drawn".
4. Fine: "Answers are sealed". Existing penalties for uncontrollable misses are question 1.
5. Nothing added. See 1.
6. Gap stated, not widened: "never in INZ. The code's starting setting gives them 60%".
7. Fine: "it's no guarantee of privacy". No income or security promise.

**Other questions**

- It says plainly "These rules describe **today's code**", with a differences list.
- It doesn't read as another chain's rules.
- A newcomer can follow it with the Words section, though the R9, R10 and #222 cells are dense.
