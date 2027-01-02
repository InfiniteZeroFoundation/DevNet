// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DINTaskCoordinator} from "../../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";
import "../../src/DINShared.sol";
import {SystemBase} from "./SystemBase.sol";

/// @title One round, played by hand.
abstract contract HandPlayed is SystemBase {
    DINTaskCoordinator internal tc;
    DINTaskAuditor internal ta;
    address internal owner = makeAddr("modelOwner");
    address[] internal aggs;
    address[] internal auds;
    uint256 internal fewerAuditors;
    bytes32 internal constant TRUE_RESULT = keccak256("true result");
    bytes32 internal constant FALSE_RESULT = keccak256("false result");
    uint256 internal constant POOL = 100 ether;

    function setUp() public {
        _deployPlatform();
        (tc, ta) = _deployModel(owner);
        _buy(owner, 0.01 ether);
        vm.startPrank(owner);
        token.approve(address(ta), type(uint256).max);
        ta.depositRewards(1, POOL);
        tc.startGI(1);
        vm.stopPrank();
    }

    // ── A round played by hand ───────────────────────────────────────────────

    function _validator(string memory name, uint256 i) internal returns (address v) {
        v = makeAddr(string.concat(name, vm.toString(i)));
        _buy(v, 0.001 ether);
        vm.startPrank(v);
        token.approve(address(stake), type(uint256).max);
        token.approve(address(tc), type(uint256).max);
        token.approve(address(ta), type(uint256).max);
        stake.registerEncryptionKey(abi.encodePacked(keccak256(abi.encode(v))));
        stake.stake(MIN_STAKE);
        vm.stopPrank();
    }

    function _owner(string memory signature) internal {
        vm.prank(owner);
        (bool ok,) = address(tc).call(abi.encodeWithSignature(signature, 1));
        require(ok, signature);
    }

    /// @dev Up to the point where auditors seal their scores.
    function _toScoring(uint256 aggregators, uint256 updates) internal {
        _owner("startDINaggregatorsRegistration(uint256)");
        for (uint256 i = 0; i < aggregators; i++) {
            aggs.push(_validator("aggregator", i));
            vm.prank(aggs[i]);
            tc.registerDINaggregator(1);
        }
        _owner("closeDINaggregatorsRegistration(uint256)");
        _owner("startDINauditorsRegistration(uint256)");
        uint256 batches = updates < 3 ? 1 : (updates + 1) / 3;
        for (uint256 i = 0; i < 3 * batches - fewerAuditors; i++) {
            auds.push(_validator("auditor", i));
            vm.prank(auds[i]);
            ta.registerDINAuditor(1);
        }
        _owner("closeDINauditorsRegistration(uint256)");
        _owner("startLMsubmissions(uint256)");
        for (uint256 i = 0; i < updates; i++) {
            vm.prank(makeAddr(string.concat("client", vm.toString(i))));
            ta.submitLocalModel(keccak256(abi.encode(i)), 1);
        }
        _owner("closeLMsubmissions(uint256)");
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAuditSeed(1);
        if (fewerAuditors > 0 || updates == 0) {
            vm.prank(owner);
            (bool ok,) = address(tc).call(abi.encodeCall(tc.createAuditorsBatches, (1)));
            if (!ok) return;
        }
        if (fewerAuditors == 0 && updates > 0) _owner("createAuditorsBatches(uint256)");
        for (uint256 b = 0; b < ta.AuditorsBatchCount(1); b++) {
            vm.prank(owner);
            ta.assignAuditTestDataset(1, b, hex"01", new bytes[](3), keccak256(abi.encode("commitment", b)));
        }
        vm.prank(owner);
        tc.setTestDataAssignedFlag(1, true);
        _owner("startLMsubmissionsEvaluation(uint256)");
    }

    /// @dev Everyone scores 90 and says yes, except `skip`, who stays silent.
    function _score(address skip) internal {
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 b = 0; b < ta.AuditorsBatchCount(1); b++) {
                (, address[] memory who, uint256[] memory idx,) = ta.getAuditorsBatch(1, b);
                for (uint256 i = 0; i < 3; i++) {
                    if (who[i] == skip) continue;
                    for (uint256 j = 0; j < idx.length; j++) {
                        vm.prank(who[i]);
                        if (pass == 0) {
                            ta.commitAuditScore(1, b, idx[j], _sealScore(90, true, who[i], 1, b, idx[j]));
                        } else {
                            ta.revealAuditScore(1, b, idx[j], 90, true, _salt(who[i]));
                        }
                    }
                }
            }
            if (pass == 0) _owner("startLMsubmissionsEvaluationReveal(uint256)");
        }
        _owner("closeLMsubmissionsEvaluation(uint256)");
    }

    function _toCombining(uint256 aggregators, uint256 updates) internal {
        _toScoring(aggregators, updates);
        _score(address(0));
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAggSeed(1);
        _owner("autoCreateTier1AndTier2(uint256)");
        _owner("startT1Aggregation(uint256)");
    }

    /// @dev Each seat gives the result listed for it; zero means no answer.
    function _combineT1(uint256 b, bytes32[3] memory results) internal {
        (, address[] memory who,,,) = tc.getTier1Batch(1, b);
        for (uint256 i = 0; i < 3; i++) {
            if (results[i] == 0) continue;
            vm.prank(who[i]);
            tc.commitT1Aggregation(1, b, _sealResult(results[i], who[i], 1, false, b));
        }
        _owner("startT1AggregationReveal(uint256)");
        for (uint256 i = 0; i < 3; i++) {
            if (results[i] == 0) continue;
            vm.prank(who[i]);
            tc.revealT1Aggregation(1, b, results[i], _salt(who[i]));
        }
    }

    function _combineT2(uint256 people) internal {
        _owner("startT2Aggregation(uint256)");
        (, address[] memory who,,) = tc.getTier2Batch(1, 0);
        for (uint256 i = 0; i < people; i++) {
            vm.prank(who[i]);
            tc.commitT2Aggregation(1, 0, _sealResult(TRUE_RESULT, who[i], 1, true, 0));
        }
        _owner("startT2AggregationReveal(uint256)");
        for (uint256 i = 0; i < people; i++) {
            vm.prank(who[i]);
            tc.revealT2Aggregation(1, 0, TRUE_RESULT, _salt(who[i]));
        }
    }

    function _all(bytes32 result) internal pure returns (bytes32[3] memory) {
        return [result, result, result];
    }

    /// @dev Everything anyone could do to bring this round to an end: a stranger
    ///      stops it, or (if still there) the owner tries every step in order.
    function _tryToEnd(bool ownerIsThere) internal {
        vm.warp(vm.getBlockTimestamp() + 365 days);
        vm.prank(makeAddr("stranger"));
        (bool stopped,) = address(tc).call(abi.encodeWithSignature("abortGI(uint256)", 1));
        if (stopped) {
            // By the design, giving the places back is a second call, open to anyone.
            vm.prank(makeAddr("stranger"));
            (bool given,) = address(tc).call(abi.encodeCall(tc.releaseGIRegistrationSlots, (1)));
            given;
        }
        if (stopped || !ownerIsThere) return;
        string[14] memory steps = [
            "startLMsubmissionsEvaluationReveal(uint256)",
            "closeLMsubmissionsEvaluation(uint256)",
            "lockAggSeed(uint256)",
            "autoCreateTier1AndTier2(uint256)",
            "startT1Aggregation(uint256)",
            "startT1AggregationReveal(uint256)",
            "finalizeT1Aggregation(uint256)",
            "startT2Aggregation(uint256)",
            "startT2AggregationReveal(uint256)",
            "finalizeT2Aggregation(uint256)",
            "slashAuditors(uint256)",
            "slashAggregators(uint256)",
            "endGI(uint256)",
            "releaseGIRegistrationSlots(uint256)"
        ];
        for (uint256 i = 0; i < steps.length; i++) {
            vm.roll(vm.getBlockNumber() + 8);
            vm.prank(owner);
            (bool ok,) = address(tc).call(abi.encodeWithSignature(steps[i], 1));
            ok;
        }
    }

    /// @dev The model owner rules on challenges today. Whether fresh, randomly
    ///      drawn validators should do it instead is open (paper 9.1, #181). If
    ///      that changes, this step has to change too.
    function _rule(bytes memory data) internal {
        vm.prank(owner);
        (bool ok,) = address(tc).call(data);
        require(ok, "setup: the owner could not rule on the challenge");
    }

    function _upholdFirstBatch() internal {
        _rule(abi.encodeCall(tc.resolveDispute, (1, DINTaskCoordinator.TierKind.Tier1, 0, true)));
    }

    function _proveFirstBatchFalse() internal {
        _rule(abi.encodeCall(tc.settleRecomputation, (1, DINTaskCoordinator.TierKind.Tier1, 0, true)));
    }

    /// @dev Over, one way or another: the validators have their places back.
    function _isOver() internal view returns (bool) {
        return stake.activeRegistrationCount(auds[0]) == 0;
    }
}

/// @title The same round with nothing wrong in it. This one must pass: it shows
///        that the failures below come from the problem and not from the setup.
contract HandPlayedRoundTest is HandPlayed {
    function test_roundWithEveryonePresentEndsWithAModel() public {
        _toCombining(6, 3);
        _combineT1(0, _all(TRUE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        _combineT2(3);
        _tryToEnd(true);
        assertTrue(_isOver());
        assertEq(uint8(tc.GIstate()), uint8(GIstates.GIended));
        (,, bool closed, bytes32 result) = tc.getTier2Batch(1, 0);
        assertTrue(closed && result == TRUE_RESULT);
        for (uint256 i = 0; i < 6; i++) assertEq(stake.slashableStakeOf(aggs[i]), MIN_STAKE);
        for (uint256 i = 0; i < 3; i++) assertEq(stake.slashableStakeOf(auds[i]), MIN_STAKE);
    }
}

/// @title Rules that today's code breaks, each on GitHub.
/// @notice EVERY TEST HERE IS EXPECTED TO FAIL until its issue is fixed, or (for
///         #433 and #194) decided another way. Each
///         one states what should be true, and takes the shortest road to the
///         place where it isn't. They run apart from the living test, so that
///         an old problem can't hide a new one:
///
///         forge test --match-path 'test/system/*' --match-contract KnownBroken
///
///         As far as possible they ask for an outcome and not for one fix, but
///         look again at each test when its issue is fixed. "The round
///         comes to an end" is true if the owner can finish it, or if anyone
///         can stop it with abortGI, the function planned in
///         Developer/design/gi-abort.md. If the fix gets another name, change _tryToEnd.
///
///         When one starts to pass, move its case into the living test and
///         update Developer/loop/system/RULES.md.
contract KnownBrokenTest is HandPlayed {
    // ── R5: every round ends, with a model or a proper stop ──────────────────

    /// @dev #222. Two of three people in one batch don't answer.
    function test_222_roundEndsWhenABatchDoesNotAnswer() public {
        _toCombining(6, 3);
        _combineT1(0, [TRUE_RESULT, bytes32(0), bytes32(0)]);
        _tryToEnd(true);
        assertTrue(_isOver(), "R5 #222: a year later, the round still can't end");
    }

    /// @dev #222. The same in the final batch, after all the other work is done.
    function test_222_roundEndsWhenTheFinalBatchDoesNotAnswer() public {
        _toCombining(6, 3);
        _combineT1(0, _all(TRUE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        _combineT2(1);
        _tryToEnd(true);
        assertTrue(_isOver(), "R5 #222: a year later, the round still can't end");
    }

    /// @dev #222. The model owner disappears. Nobody else can close the round,
    ///      so the validators' places stay taken.
    function test_222_roundEndsWhenTheOwnerDisappears() public {
        _toScoring(6, 3);
        _tryToEnd(false);
        assertTrue(_isOver(), "R5 #222: a year later, only the missing owner could end the round");
    }

    /// @dev #222 (the same way out is missing). Only two auditors signed up.
    function test_222_roundEndsWhenTooFewAuditorsSignUp() public {
        fewerAuditors = 1;
        _toScoring(6, 3);
        _tryToEnd(true);
        assertTrue(_isOver(), "R5 #222: a year later, the round still can't end");
    }

    /// @dev #402. 134 people send an update and 135 auditors sign up. Everyone is
    ///      honest and present, but drawing who scores what needs more gas than
    ///      one transaction may ask for. GasPerTransaction.t.sol has the numbers.
    /// forge-config: default.isolate = true
    function test_402_drawFitsInOneTransaction() public {
        _owner("startDINaggregatorsRegistration(uint256)");
        _owner("closeDINaggregatorsRegistration(uint256)");
        _owner("startDINauditorsRegistration(uint256)");
        for (uint256 i = 0; i < 135; i++) {
            address auditor = _validator("auditor", i);
            vm.prank(auditor);
            ta.registerDINAuditor(1);
        }
        _owner("closeDINauditorsRegistration(uint256)");
        _owner("startLMsubmissions(uint256)");
        for (uint256 i = 0; i < 134; i++) {
            vm.prank(makeAddr(string.concat("client", vm.toString(i))));
            ta.submitLocalModel(keccak256(abi.encode(i)), 1);
        }
        _owner("closeLMsubmissions(uint256)");
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAuditSeed(1);

        bytes memory draw = abi.encodeCall(tc.createAuditorsBatches, (1));
        vm.prank(owner);
        (bool fits,) = address(tc).call{gas: 16_777_216 - 21_000}(draw); // the base cost comes on top
        if (fits) return;
        _owner("createAuditorsBatches(uint256)"); // nothing else is wrong: with more gas it works
        fail("R5 #402: 134 updates and 135 auditors are too many for one transaction");
    }

    /// @dev #470. The representative bans an aggregator in the middle of a round.
    ///      Their third missed duty would put them in jail, which is refused for
    ///      someone banned, and with it everyone's penalties and the round's end.
    function test_470_roundEndsWhenSomeoneIsBanned() public {
        _toCombining(6, 3);
        (, address[] memory who,,,) = tc.getTier1Batch(1, 0);
        // Two misses from earlier rounds.
        for (uint256 i = 0; i < 2; i++) {
            vm.prank(address(tc));
            stake.slashPartial(who[2], 3 ether, "missed", 1);
        }
        vm.prank(rep);
        stake.blacklistValidator(who[2]);
        _combineT1(0, [TRUE_RESULT, TRUE_RESULT, bytes32(0)]);
        _owner("finalizeT1Aggregation(uint256)");
        _combineT2(3);
        _tryToEnd(true);
        assertTrue(_isOver(), "R5 #470: a ban froze the round for everyone");
    }

    /// @dev #440. Nobody sends an update.
    function test_440_roundEndsWithNoUpdates() public {
        _toScoring(6, 0);
        _tryToEnd(true);
        assertTrue(_isOver(), "R5 #440: no updates freeze the round");
    }

    /// @dev #440. Everyone did their job, but only two updates came in.
    function test_440_roundEndsWithTwoAcceptedUpdates() public {
        _toScoring(6, 2);
        _score(address(0));
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAggSeed(1);
        assertEq(ta.approvedModelIndexes(1).length, 2);
        _tryToEnd(true);
        assertTrue(_isOver(), "R5 #440: two accepted updates freeze the round");
    }

    /// @dev #440. One update came in. It never gets a batch, so nobody scores it.
    function test_440_roundEndsWithOneUpdate() public {
        _toScoring(6, 1);
        _owner("startLMsubmissionsEvaluationReveal(uint256)");
        _tryToEnd(true);
        assertTrue(_isOver(), "R5 #440: a single update freezes the round");
    }

    /// @dev #431. Three updates, and only three aggregators came.
    function test_431_finishedRoundHasAModel() public {
        _toScoring(3, 3);
        _score(address(0));
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAggSeed(1);
        vm.prank(owner);
        (bool drawn,) = address(tc).call(abi.encodeCall(tc.autoCreateTier1AndTier2, (1)));
        if (!drawn) {
            // Refusing to go on without a final batch is fine, if the round can still end.
            _tryToEnd(true);
            assertTrue(_isOver(), "R5 #431: no final batch, and the round is frozen instead");
            return;
        }
        _owner("startT1Aggregation(uint256)");
        _combineT1(0, _all(TRUE_RESULT));
        _tryToEnd(true);
        (bool ok,) = address(tc).staticcall(abi.encodeCall(tc.getTier2Batch, (1, 0)));
        assertTrue(ok || tc.GIstate() != GIstates.GIended, "R5 #431: the round finished and paid out, but there is no model");
    }

    // ── R3: nobody honest is punished ────────────────────────────────────────

    /// @dev #433, needs a decision first: the paper's own tie rule leads here
    ///      (5.1 step 8). One cheat, one honest person, one missing. The cheat happens
    ///      to sit first, so the false result stands and the honest one pays.
    function test_433_honestAggregatorIsNotOutvotedByOneCheat() public {
        _toCombining(6, 3);
        (, address[] memory who,,,) = tc.getTier1Batch(1, 0);
        _combineT1(0, [FALSE_RESULT, TRUE_RESULT, bytes32(0)]);
        vm.prank(owner);
        (bool accepted,) = address(tc).call(abi.encodeCall(tc.finalizeT1Aggregation, (1)));
        if (!accepted) return; // two answers that don't match may also count as no answer
        _combineT2(3);
        _owner("finalizeT2Aggregation(uint256)");
        _owner("slashAuditors(uint256)");
        _owner("slashAggregators(uint256)");
        assertEq(stake.slashableStakeOf(who[1]), MIN_STAKE, "R3 #433: the honest aggregator lost their stake");
    }

    /// @dev #194, needs a decision first: the paper doesn't say whether the
    ///      honest person gets their stake back. A false result is proven. The honest person who disagreed
    ///      with it was punished for that, and gets nothing back.
    function test_194_provenFalseResultRestoresTheHonestDissenter() public {
        _toCombining(6, 3);
        (, address[] memory who,,,) = tc.getTier1Batch(1, 0);
        _combineT1(0, [FALSE_RESULT, FALSE_RESULT, TRUE_RESULT]);
        _owner("finalizeT1Aggregation(uint256)");
        (, address[] memory final_,,) = tc.getTier2Batch(1, 0);
        vm.prank(final_[0]);
        tc.openDispute(1, DINTaskCoordinator.TierKind.Tier1, 0);
        _combineT2(3);
        _owner("finalizeT2Aggregation(uint256)");
        _owner("slashAuditors(uint256)");
        _owner("slashAggregators(uint256)");
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockDisputeSeed(1, DINTaskCoordinator.TierKind.Tier1, 0);
        _upholdFirstBatch();
        _proveFirstBatchFalse();
        assertEq(stake.slashableStakeOf(who[2]), MIN_STAKE, "R3 #194: proven right, and still punished");
    }

    /// @dev #194. The other half: the result that was proven false still counts.
    function test_194_provenFalseResultLeavesTheModel() public {
        _toCombining(6, 3);
        _combineT1(0, _all(FALSE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        vm.prank(auds[0]);
        tc.openDispute(1, DINTaskCoordinator.TierKind.Tier1, 0);
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockDisputeSeed(1, DINTaskCoordinator.TierKind.Tier1, 0);
        _upholdFirstBatch();
        _proveFirstBatchFalse();
        (,,,, bytes32 result) = tc.getTier1Batch(1, 0);
        assertTrue(result != FALSE_RESULT, "R6 #194: proven false, and still part of the model");
    }

    /// @dev #181. Three people are drawn to recompute a result. The contract
    ///      gives them no way to answer. The owner stays silent, and they pay.
    function test_181_recountGroupIsNotPunishedForTheOwnersSilence() public {
        _toCombining(6, 3);
        _combineT1(0, _all(TRUE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        vm.prank(auds[0]);
        tc.openDispute(1, DINTaskCoordinator.TierKind.Tier1, 0);
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockDisputeSeed(1, DINTaskCoordinator.TierKind.Tier1, 0);
        _upholdFirstBatch();
        address drawn = tc.reEvaluationAssignees(1, DINTaskCoordinator.TierKind.Tier1, 0, 0);
        vm.warp(vm.getBlockTimestamp() + 2 days + 1);
        tc.expireDispute(1, DINTaskCoordinator.TierKind.Tier1, 0);
        assertEq(stake.slashableStakeOf(drawn), MIN_STAKE, "R3 #181: punished for not doing what nobody could do");
    }

    /// @dev #181. The owner never rules on a challenge. Nobody else can close it,
    ///      so the challenger's bond stays locked.
    function test_181_bondComesBackWhenTheOwnerNeverRules() public {
        _toCombining(6, 3);
        _combineT1(0, _all(TRUE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        uint256 purse = token.balanceOf(auds[0]);
        vm.prank(auds[0]);
        tc.openDispute(1, DINTaskCoordinator.TierKind.Tier1, 0);
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockDisputeSeed(1, DINTaskCoordinator.TierKind.Tier1, 0);
        vm.warp(vm.getBlockTimestamp() + 365 days);
        (bool closed,) = address(tc).call(
            abi.encodeCall(tc.expireDispute, (1, DINTaskCoordinator.TierKind.Tier1, 0))
        );
        closed;
        vm.prank(auds[0]);
        (bool claimed,) = address(tc).call(abi.encodeCall(tc.claimDisputeBond, ()));
        claimed;
        assertEq(token.balanceOf(auds[0]), purse, "R1 #181: a year later, the bond is still locked");
    }

    /// @dev #441. An auditor challenges the test data. The owner never answers, so
    ///      the challenge is upheld.
    function test_441_auditorWhoWinsADisputeIsNotPunished() public {
        _toScoring(6, 3);
        address right = auds[0];
        vm.prank(right);
        ta.openTestDataDispute(1, 0);
        _score(right);
        vm.roll(vm.getBlockNumber() + 7201);
        ta.closeExpiredDispute(1, 0);
        tc.lockAggSeed(1);
        if (tc.GIstate() != GIstates.AggSeedLocked) {
            vm.roll(vm.getBlockNumber() + 8);
            tc.lockAggSeed(1);
        }
        _owner("autoCreateTier1AndTier2(uint256)");
        _owner("startT1Aggregation(uint256)");
        _combineT1(0, _all(TRUE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        _combineT2(3);
        _owner("finalizeT2Aggregation(uint256)");
        _owner("slashAuditors(uint256)");
        assertEq(stake.slashableStakeOf(right), MIN_STAKE, "R3 #441: won the challenge, and still punished");
    }

    // ── R4: only people registered for a job can lose stake over it ──────────

    /// @dev #439. Decided: a proven false result costs the whole stake. The code
    ///      takes the minimum. DON'T fix this before #181: today "proven" means
    ///      the model owner said so, and the paper (8.1) asks for a fresh group's
    ///      recomputation. A file that is only rounded
    ///      differently must not count as false. This test must then go through
    ///      that recomputation.
    function test_439_provenFalseResultCostsTheWholeStake() public {
        _toCombining(6, 3);
        (, address[] memory who,,,) = tc.getTier1Batch(1, 0);
        vm.prank(who[0]);
        stake.stake(9 * MIN_STAKE);
        _combineT1(0, _all(FALSE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        vm.prank(auds[0]);
        tc.openDispute(1, DINTaskCoordinator.TierKind.Tier1, 0);
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockDisputeSeed(1, DINTaskCoordinator.TierKind.Tier1, 0);
        _upholdFirstBatch();
        _proveFirstBatchFalse();
        assertEq(stake.slashableStakeOf(who[0]), 0, "R4 #439: proven false, and most of the stake is left");
    }

    /// @dev #434. Any authorized contract can take stake from anyone.
    function test_434_contractCannotPunishAStranger() public {
        address stranger = _validator("stranger", 0);
        address otherModel = makeAddr("another model's authorized contract");
        vm.prank(rep);
        platform.addSlasherContract(otherModel);
        vm.prank(otherModel);
        (bool ok,) = address(stake).call(abi.encodeCall(stake.slash, (stranger, MIN_STAKE, "no reason")));
        assertFalse(ok, "R4 #434: someone who never joined that model lost their stake");
    }

    // ── R9: every accepted update counts ─────────────────────────────────────

    /// @dev #466. Seven updates come
    ///      in. Two batches take six, and nobody ever looks at the seventh.
    function test_466_everyUpdateIsScored() public {
        _toScoring(6, 7);
        uint256 seated;
        for (uint256 b = 0; b < ta.AuditorsBatchCount(1); b++) {
            (,, uint256[] memory idx,) = ta.getAuditorsBatch(1, b);
            seated += idx.length;
        }
        assertEq(seated, 7, "R9 #466: an update was never scored, and nobody was told");
    }

    /// @dev #432. Four updates are accepted, one is left out, nobody is told.
    function test_432_everyAcceptedUpdateIsCombined() public {
        // Five sent in two audit batches; the last one of four accepted has no T1 batch.
        _toScoring(9, 5);
        _scoreAllButOne();
        assertEq(ta.approvedModelIndexes(1).length, 4);
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAggSeed(1);
        _owner("autoCreateTier1AndTier2(uint256)");
        uint256 combined;
        for (uint256 b = 0; b < tc.tier1BatchCount(1); b++) {
            (,, uint256[] memory idx,,) = tc.getTier1Batch(1, b);
            combined += idx.length;
        }
        assertEq(combined, 4, "R9 #432: an accepted update was dropped without a word");
    }

    /// @dev The first update of the first batch gets a no from everyone.
    function _scoreAllButOne() internal {
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 b = 0; b < ta.AuditorsBatchCount(1); b++) {
                (, address[] memory who, uint256[] memory idx,) = ta.getAuditorsBatch(1, b);
                for (uint256 i = 0; i < 3; i++) {
                    for (uint256 j = 0; j < idx.length; j++) {
                        bool yes = b + j > 0;
                        uint256 score = yes ? 90 : 10;
                        vm.prank(who[i]);
                        if (pass == 0) {
                            ta.commitAuditScore(1, b, idx[j], _sealScore(score, yes, who[i], 1, b, idx[j]));
                        } else {
                            ta.revealAuditScore(1, b, idx[j], score, yes, _salt(who[i]));
                        }
                    }
                }
            }
            if (pass == 0) _owner("startLMsubmissionsEvaluationReveal(uint256)");
        }
        _owner("closeLMsubmissionsEvaluation(uint256)");
    }

    // ── R12: issuance is kept for rounds that really run ─────────────────────

    /// @dev #238. A passer-by spends the whole schedule on rounds that will
    ///      never happen.
    function test_238_issuanceIsKeptForRealRounds() public {
        for (uint256 i = 0; i < EMISSION_EPOCH_LENGTH * EMISSION_MAX_EPOCHS; i++) {
            try emission.fundGI(1e12 + i, address(ta)) {} catch {}
        }
        try emission.fundGI(2, address(ta)) {}
        catch {
            fail("R12 #238: nothing is left for the next real round");
        }
    }
}
