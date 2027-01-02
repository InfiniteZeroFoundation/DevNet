// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {TransparentUpgradeableProxy} from
    "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";

import {DinToken} from "../src/DinToken.sol";
import {DinCoordinator} from "../src/DinCoordinator.sol";
import {DinValidatorStake} from "../src/DinValidatorStake.sol";
import {DinTreasury} from "../src/DinTreasury.sol";
import {DINTaskCoordinator} from "../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../src/DINTaskAuditor.sol";
import {EnabledModelRegistry} from "./utils/EnabledModelRegistry.sol";

/// @title Does each step of a round fit in one transaction? (issues #402, #78)
///        This contract plays and measures; the tests are in the one below it.
///
/// @notice OP Sepolia rejects a transaction that asks for more than 16,777,216
///         gas (EIP-7825). Some steps of a round go through every submission or
///         every batch in one call. If such a call needs more than the limit,
///         the round can't go on.
///
///         These tests play real rounds with 300 auditors and 300 aggregators,
///         the most that may register, and find the smallest gas limit with
///         which each of those calls works.
///
///         forge test --match-contract GasPerTransaction -vv
///
///         Any other size, without comparing (PLAY is the order in `Play`):
///         RECORD=true N=250 PLAY=0 VALIDATORS=90 \
///             forge test --match-test test_anySize -vv
///
///         The results, explained: Developer/design/gas-per-transaction.md
///
/// @dev    How it measures:
///         - `isolate` (switched on per test below) makes each call its own
///           transaction. It pays the 21,000 base cost and the cost of its
///           data, and nothing is already warm from an earlier call.
///         - The number is the gas LIMIT a sender has to set, not the gas on
///           the receipt. That is what the cap looks at. It is higher, because
///           refunds come only at the end, and because each contract keeps back
///           1/64 of its gas when it calls another.
///         - It is found by trying: the same call, from the same state, with
///           less and less gas. It is at most 0.1% too high.
///         - Each number is compared with the one recorded below. More than 5%
///           off means the contracts changed: measure again and update both
///           this file and the page.
abstract contract GasRound is Test {
    uint256 internal constant CAP = 16_777_216;
    uint256 internal constant BASE = 21_000;
    /// @dev Of each kind. 300 is what MAX_REGISTERED_AUDITORS and _AGGREGATORS allow.
    uint256 internal immutable VALIDATORS = vm.envOr("VALIDATORS", uint256(300));
    uint256 internal constant GI = 1;
    bytes32 internal constant SALT = "salt";

    /// @dev Who misbehaves in the round, and how much it costs to punish them.
    enum Play {
        EveryoneAnswers,
        AuditorsMissOnce, // every auditor leaves out their last score; nobody has a past
        AuditorsWorstCase, // the same, and every one of them has missed before (see _givePast)
        AggregatorsMissOnce, // in each batch one is missing and one has another result
        AggregatorsWorstCase
    }

    DinToken internal token;
    DinCoordinator internal platform;
    DinValidatorStake internal stake;
    DINTaskCoordinator internal tc;
    DINTaskAuditor internal ta;
    address internal secondModel = makeAddr("second model");
    address internal thirdModel = makeAddr("third model");

    address[] internal aggs;
    address[] internal auds;

    // ── Setting up ───────────────────────────────────────────────────────────

    function _proxy(address impl, bytes memory init) private returns (address) {
        return address(new TransparentUpgradeableProxy(impl, address(this), init));
    }

    function setUp() public {
        address treasury = _proxy(address(new DinTreasury()), abi.encodeCall(DinTreasury.initialize, ()));
        token = DinToken(_proxy(address(new DinToken()), abi.encodeCall(DinToken.initialize, ())));
        platform = DinCoordinator(
            _proxy(address(new DinCoordinator()), abi.encodeCall(DinCoordinator.initialize, (address(token))))
        );
        token.setCoordinator(address(platform));
        stake = DinValidatorStake(
            _proxy(
                address(new DinValidatorStake()),
                abi.encodeCall(DinValidatorStake.initialize, (address(token), address(platform)))
            )
        );
        platform.updateValidatorStakeContract(address(stake));
        stake.setSlashTreasury(treasury);

        tc = new DINTaskCoordinator(address(stake), 1);
        ta = new DINTaskAuditor(address(stake), address(tc), 1, address(new EnabledModelRegistry()));
        tc.setDINTaskAuditorContract(address(ta));
        platform.addSlasherContract(address(tc));
        platform.addSlasherContract(address(ta));
        platform.addSlasherContract(secondModel);
        platform.addSlasherContract(thirdModel);
        tc.setDINTaskCoordinatorAsSlasher();
        tc.setDINTaskAuditorAsSlasher();
        tc.setGenesisModelIpfsHash("genesis");
        tc.setDinToken(address(token));
        ta.setDinToken(address(token));

        platform.depositAndMint{value: 1 ether}();
        token.approve(address(ta), type(uint256).max);
        ta.depositRewards(GI, 1 ether);

        for (uint256 i; i < VALIDATORS; i++) {
            aggs.push(_validator("aggregator", i));
            auds.push(_validator("auditor", i));
        }
    }

    function _validator(string memory job, uint256 i) private returns (address who) {
        who = makeAddr(string.concat(job, vm.toString(i)));
        token.transfer(who, 200 ether);
        vm.startPrank(who);
        token.approve(address(stake), type(uint256).max);
        stake.stake(100 ether);
        stake.registerEncryptionKey(abi.encode(who));
        vm.stopPrank();
    }

    /// @dev The past that makes the next miss the most expensive one to punish:
    ///      two earlier misses in this model and three in others. The next is
    ///      the third here and the sixth overall, so both counters run out, are
    ///      cleared, and the person goes to jail. The model contracts are
    ///      impersonated, because playing those earlier rounds takes too long.
    function _givePast(address who, address thisModel) private {
        for (uint256 k; k < 5; k++) {
            vm.prank(k < 2 ? thisModel : k < 4 ? secondModel : thirdModel);
            stake.slashPartial(who, 3 ether, "earlier miss", GI);
        }
    }

    // ── Measuring ────────────────────────────────────────────────────────────

    function _works(address from, address to, bytes memory data, uint256 limit) internal returns (bool ok) {
        vm.resetGasMetering();
        uint256 before = vm.snapshotState();
        vm.prank(from);
        (ok,) = to.call{gas: limit - BASE}(data);
        vm.revertToState(before);
    }

    /// @dev The smallest gas limit with which the call works. Changes nothing.
    function _limitNeeded(address from, address to, bytes memory data) internal returns (uint256 enough) {
        uint256 tooLittle = BASE;
        enough = 1_000_000;
        while (!_works(from, to, data, enough)) {
            tooLittle = enough;
            enough *= 2;
            assertLt(enough, 1 << 29, "the call doesn't work with any amount of gas");
        }
        while (enough - tooLittle > enough / 1000) {
            uint256 middle = (tooLittle + enough) / 2;
            if (_works(from, to, data, middle)) enough = middle;
            else tooLittle = middle;
        }
    }

    function _check(string memory name, uint256 n, uint256 measured, uint256 recorded) internal view {
        console.log(
            string.concat(
                vm.toString(n), " | ", name, " | ", vm.toString(measured), measured > CAP ? " | DOES NOT FIT" : " | fits"
            )
        );
        if (vm.envOr("RECORD", false)) return;
        assertApproxEqRel(measured, recorded, 0.05e18, string.concat(name, ": not the recorded number any more"));
        assertEq(measured > CAP, recorded > CAP, string.concat(name, ": fits, where it didn't, or the other way round"));
    }

    /// @dev Measures a step the model owner takes, then takes it.
    function _step(string memory name, uint256 n, bytes memory data, uint256 recorded) internal {
        _check(name, n, _limitNeeded(address(this), address(tc), data), recorded);
        _take(data);
    }

    function _take(bytes memory data) internal {
        (bool ok, bytes memory why) = address(tc).call(data);
        assertTrue(ok, vm.toString(why));
    }

    function _max(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a : b;
    }

    // ── Playing a round ──────────────────────────────────────────────────────

    function _nextSeed() internal {
        vm.roll(vm.getBlockNumber() + tc.disputeSeedDelay() + 1);
    }

    function _registerAndSubmit(uint256 n) internal {
        tc.startGI(GI);
        tc.startDINaggregatorsRegistration(GI);
        for (uint256 i; i < VALIDATORS; i++) {
            vm.prank(aggs[i]);
            tc.registerDINaggregator(GI);
        }
        tc.closeDINaggregatorsRegistration(GI);
        tc.startDINauditorsRegistration(GI);
        for (uint256 i; i < VALIDATORS; i++) {
            vm.prank(auds[i]);
            ta.registerDINAuditor(GI);
        }
        tc.closeDINauditorsRegistration(GI);
        tc.startLMsubmissions(GI);
        for (uint256 i; i < n; i++) {
            vm.resetGasMetering();
            vm.prank(address(uint160(0x10000 + i)));
            ta.submitLocalModel(bytes32(i + 1), GI);
        }
        tc.closeLMsubmissions(GI);
        _nextSeed();
        tc.lockAuditSeed(GI);
    }

    /// @dev Worst case for drawing the audit batches: everyone who isn't needed
    ///      has left since registering, so replacements have to be searched for.
    function _drawLimit(uint256 batches) internal returns (uint256 worst) {
        bytes memory draw = abi.encodeCall(tc.createAuditorsBatches, (GI));
        worst = _limitNeeded(address(this), address(tc), draw);
        uint256 before = vm.snapshotState();
        for (uint256 i; i < VALIDATORS - 3 * batches; i++) {
            vm.prank(auds[i]);
            stake.unstake(100 ether);
        }
        worst = _max(worst, _limitNeeded(address(this), address(tc), draw));
        vm.revertToState(before);
    }

    /// @dev Sizes as the contract describes them: a 125-byte sealed address of
    ///      the test data, and for each auditor a 92-byte sealed key.
    function _testData(uint256 b) internal view returns (bytes memory) {
        bytes[] memory keys = new bytes[](3);
        for (uint256 i; i < 3; i++) {
            keys[i] = abi.encodePacked(keccak256(abi.encode(b, i)), keccak256("key"), bytes28(keccak256("rest")));
        }
        bytes memory where = abi.encodePacked(keccak256("a"), keccak256("b"), keccak256("c"), bytes29(keccak256("d")));
        return abi.encodeCall(ta.assignAuditTestDataset, (GI, b, where, keys, bytes32(b + 1)));
    }

    function _assignTestData() internal {
        uint256 batches = ta.AuditorsBatchCount(GI);
        for (uint256 b; b < batches; b++) {
            (bool ok,) = address(ta).call(_testData(b));
            assertTrue(ok);
        }
    }

    /// @dev Seat 0 gives 99, seat 1 89, seat 2 79: the order that takes longest
    ///      to sort. When `refuse` is set, only seat 0 votes for the update.
    function _answer(bool refuse, uint256 k) internal pure returns (uint256 score, bool vote) {
        return (99 - 10 * k, !refuse || k == 0);
    }

    function _score(bool refuse, bool leaveOutLast) internal {
        uint256 batches = ta.AuditorsBatchCount(GI);
        for (uint256 pass; pass < 2; pass++) {
            for (uint256 b; b < batches; b++) {
                vm.resetGasMetering();
                (, address[] memory seats, uint256[] memory models,) = ta.getAuditorsBatch(GI, b);
                for (uint256 j; j < models.length; j++) {
                    if (pass == 1 && leaveOutLast && j == models.length - 1) break;
                    for (uint256 k; k < 3; k++) {
                        (uint256 score, bool vote) = _answer(refuse, k);
                        vm.prank(seats[k]);
                        if (pass == 1) {
                            ta.revealAuditScore(GI, b, models[j], score, vote, SALT);
                        } else {
                            bytes32 seal = keccak256(abi.encode(score, vote, SALT, seats[k], GI, b, models[j]));
                            ta.commitAuditScore(GI, b, models[j], seal);
                        }
                    }
                }
            }
            if (pass == 0) tc.startLMsubmissionsEvaluationReveal(GI);
        }
    }

    /// @dev Worst case for closing the evaluation: every update is voted down.
    function _closeLimit() internal returns (uint256 worst) {
        bytes memory close = abi.encodeCall(tc.closeLMsubmissionsEvaluation, (GI));
        uint256 before = vm.snapshotState();
        _score(true, false);
        worst = _limitNeeded(address(this), address(tc), close);
        vm.revertToState(before);
        _score(false, false);
        worst = _max(worst, _limitNeeded(address(this), address(tc), close));
    }

    /// @dev Both tiers. The first `howMany` of each batch answer, and each has a
    ///      different result unless `agree` is set.
    function _aggregate(bool t2, uint256 howMany, bool agree) internal {
        DINTaskCoordinator.TierKind tier =
            t2 ? DINTaskCoordinator.TierKind.Tier2 : DINTaskCoordinator.TierKind.Tier1;
        uint256 batches = t2 ? (_hasT2() ? 1 : 0) : tc.tier1BatchCount(GI);
        for (uint256 pass; pass < 2; pass++) {
            for (uint256 b; b < batches; b++) {
                vm.resetGasMetering();
                address[] memory seats;
                if (t2) (, seats,,) = tc.getTier2Batch(GI, 0);
                else (, seats,,,) = tc.getTier1Batch(GI, b);
                for (uint256 k; k < howMany; k++) {
                    bytes32 result = bytes32(agree ? 1 : k + 1);
                    bytes32 seal = keccak256(abi.encode(result, SALT, seats[k], GI, tier, b));
                    vm.prank(seats[k]);
                    if (pass == 0) t2 ? tc.commitT2Aggregation(GI, b, seal) : tc.commitT1Aggregation(GI, b, seal);
                    else t2 ? tc.revealT2Aggregation(GI, b, result, SALT) : tc.revealT1Aggregation(GI, b, result, SALT);
                }
            }
            if (pass == 0) t2 ? tc.startT2AggregationReveal(GI) : tc.startT1AggregationReveal(GI);
        }
    }

    function _hasT2() internal view returns (bool) {
        return tc.tier1BatchCount(GI) < VALIDATORS / 3;
    }

    /// @dev How many batches a round of `n` gets: one for every three updates,
    ///      two left over are enough for one more, and three people are needed
    ///      for each.
    function _batchesFor(uint256 n) internal view returns (uint256 batches) {
        batches = (n + 1) / 3;
        if (batches > VALIDATORS / 3) batches = VALIDATORS / 3;
    }

    /// @param recorded In order. EveryoneAnswers: draw the audit batches, confirm
    ///        the test data, close the evaluation, draw the aggregation batches,
    ///        close T1, close T2, give back places. Otherwise: punish.
    function _round(uint256 n, Play play, uint256[7] memory recorded) internal {
        bool measure = play == Play.EveryoneAnswers;
        bool auditorsMiss = play == Play.AuditorsMissOnce || play == Play.AuditorsWorstCase;
        bool aggregatorsMiss = play == Play.AggregatorsMissOnce || play == Play.AggregatorsWorstCase;
        bool worst = play == Play.AuditorsWorstCase || play == Play.AggregatorsWorstCase;

        if (worst) {
            ta.setS3SlashingEnabled(true); // off by default; more to read when on
            for (uint256 i; i < VALIDATORS; i++) {
                vm.resetGasMetering();
                _givePast(auds[i], address(ta));
                _givePast(aggs[i], address(tc));
            }
        }

        _registerAndSubmit(n);
        if (measure) _check("createAuditorsBatches", n, _drawLimit(_batchesFor(n)), recorded[0]);
        _take(abi.encodeCall(tc.createAuditorsBatches, (GI)));
        assertEq(ta.AuditorsBatchCount(GI), _batchesFor(n), "not the round this was meant to measure");

        _assignTestData();
        if (measure) {
            _step("setTestDataAssignedFlag", n, abi.encodeCall(tc.setTestDataAssignedFlag, (GI, true)), recorded[1]);
        } else {
            tc.setTestDataAssignedFlag(GI, true);
        }
        tc.startLMsubmissionsEvaluation(GI);

        if (measure) _check("closeLMsubmissionsEvaluation", n, _closeLimit(), recorded[2]);
        else _score(false, auditorsMiss);
        _take(abi.encodeCall(tc.closeLMsubmissionsEvaluation, (GI)));

        _nextSeed();
        tc.lockAggSeed(GI);
        if (measure) {
            _step("autoCreateTier1AndTier2", n, abi.encodeCall(tc.autoCreateTier1AndTier2, (GI)), recorded[3]);
        } else {
            tc.autoCreateTier1AndTier2(GI);
        }
        if (!auditorsMiss) {
            assertEq(tc.tier1BatchCount(GI), _batchesFor(3 * _batchesFor(n)), "not every update was accepted");
        }

        tc.startT1Aggregation(GI);
        _aggregate(false, aggregatorsMiss ? 2 : 3, false);
        if (measure) {
            _step("finalizeT1Aggregation", n, abi.encodeCall(tc.finalizeT1Aggregation, (GI)), recorded[4]);
        } else {
            tc.finalizeT1Aggregation(GI);
        }
        tc.startT2Aggregation(GI);
        _aggregate(true, aggregatorsMiss ? 2 : 3, false);
        if (measure && _hasT2()) {
            _step("finalizeT2Aggregation", n, abi.encodeCall(tc.finalizeT2Aggregation, (GI)), recorded[5]);
        } else {
            tc.finalizeT2Aggregation(GI);
        }

        // Leaving after the work is done moves stake to a second pot, and a
        // penalty then has to be taken from both.
        for (uint256 i; worst && i < VALIDATORS; i++) {
            vm.prank(auds[i]);
            stake.unstake(80 ether);
            vm.prank(aggs[i]);
            stake.unstake(80 ether);
        }
        bytes memory punish = abi.encodeCall(tc.slashAuditors, (GI));
        if (auditorsMiss) _step(worst ? "slashAuditors, worst" : "slashAuditors, first miss", n, punish, recorded[0]);
        else tc.slashAuditors(GI);
        punish = abi.encodeCall(tc.slashAggregators, (GI));
        if (aggregatorsMiss) {
            _step(worst ? "slashAggregators, worst" : "slashAggregators, first miss", n, punish, recorded[0]);
        } else {
            tc.slashAggregators(GI);
        }
        _checkPunished(n, auditorsMiss, aggregatorsMiss, worst);

        tc.endGI(GI);
        if (measure) {
            _step("releaseGIRegistrationSlots", n, abi.encodeCall(tc.releaseGIRegistrationSlots, (GI)), recorded[6]);
        }
    }

    /// @dev The punishing calls are only worth measuring if they punished.
    function _checkPunished(uint256 n, bool auditorsMiss, bool aggregatorsMiss, bool worst) private view {
        uint256 punished;
        uint256 jailed;
        for (uint256 i; i < VALIDATORS; i++) {
            address who = auditorsMiss ? auds[i] : aggs[i];
            if (stake.slashableStakeOf(who) < (worst ? 85 ether : 100 ether)) punished++;
            if (stake.s5EscalationEpoch(who) > 0) jailed++;
        }
        uint256 batches = _batchesFor(n);
        if (auditorsMiss) {
            assertEq(punished, 3 * batches, "every auditor with a seat should pay");
            assertEq(jailed, worst ? 3 * batches : 0);
        } else if (aggregatorsMiss) {
            uint256 all = batches + (_hasT2() ? 1 : 0);
            assertEq(punished, 2 * all, "two in every batch should pay");
            assertEq(jailed, worst ? all : 0);
        }
    }
}

contract GasPerTransactionTest is GasRound {
    // ── Every call that grows with the round, by number of updates ───────────

    /// forge-config: default.isolate = true
    function test_answered_00100() public {
        _round(100, Play.EveryoneAnswers, [uint256(14_156_250), 121_982, 8_007_812, 11_781_250, 5_640_625, 209_820, 6_875_000]);
    }

    /// forge-config: default.isolate = true
    function test_answered_00500() public {
        _round(500, Play.EveryoneAnswers, [uint256(37_781_250), 274_832, 24_171_875, 31_156_250, 16_968_750, 0, 6_875_000]);
    }

    /// forge-config: default.isolate = true
    function test_answered_01000() public {
        _round(1000, Play.EveryoneAnswers, [uint256(38_312_500), 274_832, 24_171_875, 32_562_500, 16_968_750, 0, 6_875_000]);
    }

    /// forge-config: default.isolate = true
    function test_answered_02000() public {
        _round(2000, Play.EveryoneAnswers, [uint256(39_468_750), 274_832, 24_171_875, 35_375_000, 16_968_750, 0, 6_875_000]);
    }

    /// forge-config: default.isolate = true
    function test_answered_10000() public {
        _round(10000, Play.EveryoneAnswers, [uint256(52_125_000), 274_832, 24_171_875, 57_718_750, 16_968_750, 0, 6_875_000]);
    }

    // ── Punishing. At most 300 people have a seat, so 500 is as bad as it gets ─

    /// forge-config: default.isolate = true
    function test_auditorsMissOnce_00100() public {
        _round(100, Play.AuditorsMissOnce, [uint256(13_828_125), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsMissOnce_00500() public {
        _round(500, Play.AuditorsMissOnce, [uint256(41_656_250), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsWorst_00100() public {
        _round(100, Play.AuditorsWorstCase, [uint256(18_171_875), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsWorst_00500() public {
        _round(500, Play.AuditorsWorstCase, [uint256(54_843_750), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsMissOnce_00100() public {
        _round(100, Play.AggregatorsMissOnce, [uint256(6_054_687), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsMissOnce_00500() public {
        _round(500, Play.AggregatorsMissOnce, [uint256(17_609_375), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsWorst_00100() public {
        _round(100, Play.AggregatorsWorstCase, [uint256(7_296_875), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsWorst_00500() public {
        _round(500, Play.AggregatorsWorstCase, [uint256(21_296_875), 0, 0, 0, 0, 0, 0]);
    }

    // ── The largest round with 300 auditors in which the call still fits ─────

    /// forge-config: default.isolate = true
    function test_largest_drawingAuditBatches() public {
        uint256 before = vm.snapshotState();
        _registerAndSubmit(121);
        _check("createAuditorsBatches", 121, _drawLimit(_batchesFor(121)), 16_609_375);
        vm.revertToState(before);
        _registerAndSubmit(122);
        _check("createAuditorsBatches", 122, _drawLimit(_batchesFor(122)), 16_906_250);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsMissOnce_00121() public {
        _round(121, Play.AuditorsMissOnce, [uint256(16_734_375), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsMissOnce_00122() public {
        _round(122, Play.AuditorsMissOnce, [uint256(17_140_625), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsWorst_00091() public {
        _round(91, Play.AuditorsWorstCase, [uint256(16_531_250), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsWorst_00092() public {
        _round(92, Play.AuditorsWorstCase, [uint256(17_062_500), 0, 0, 0, 0, 0, 0]);
    }

    // ── Disputes, and calls that go through one batch ────────────────────────

    /// @dev Same shuffle as DINTaskCoordinator._shuffleAddressArray.
    function _shuffled(address[] memory pool, bytes32 seed) private pure returns (address[] memory) {
        for (uint256 i = pool.length - 1; i > 0; i--) {
            uint256 j = uint256(keccak256(abi.encodePacked(seed, i, pool.length))) % (i + 1);
            (pool[i], pool[j]) = (pool[j], pool[i]);
        }
        return pool;
    }

    /// @dev Worst case for drawing a recount group: only three people are left
    ///      who may do it, and they come last in the draw.
    function _leaveOnlyTheLastThree() private {
        (, address[] memory accused,,,) = tc.getTier1Batch(GI, 0);
        (,,,,,,,, bytes32 seed) = tc.disputes(GI, DINTaskCoordinator.TierKind.Tier1, 0);
        address[] memory pool = _shuffled(tc.getDINtaskAggregators(GI), seed);
        uint256 kept;
        for (uint256 i = pool.length; i > 0; i--) {
            address who = pool[i - 1];
            bool isAccused = who == accused[0] || who == accused[1] || who == accused[2];
            if (!isAccused && kept < 3) {
                kept++;
                continue;
            }
            vm.prank(who);
            stake.unstake(95 ether); // keeps 5, so a penalty of 10 takes from both pots
        }
    }

    /// forge-config: default.isolate = true
    function test_disputesAndSingleBatches() public {
        _registerAndSubmit(9);
        tc.createAuditorsBatches(GI);
        _check(
            "assignAuditTestDataset", 3, _limitNeeded(address(this), address(ta), _testData(0)), 499_027
        );
        _assignTestData();
        tc.setTestDataAssignedFlag(GI, true);
        tc.startLMsubmissionsEvaluation(GI);
        _score(false, true); // everything but the last update of each batch

        (, address[] memory seats, uint256[] memory models,) = ta.getAuditorsBatch(GI, 0);
        uint256 worst;
        for (uint256 k; k < 3; k++) {
            (uint256 score,) = _answer(false, k);
            bytes memory reveal = abi.encodeCall(ta.revealAuditScore, (GI, 0, models[2], score, true, SALT));
            worst = _max(worst, _limitNeeded(seats[k], address(ta), reveal));
            vm.prank(seats[k]);
            ta.revealAuditScore(GI, 0, models[2], score, true, SALT);
        }
        _check("revealAuditScore", 3, worst, 173_608);

        tc.closeLMsubmissionsEvaluation(GI);
        _nextSeed();
        tc.lockAggSeed(GI);
        tc.autoCreateTier1AndTier2(GI);
        tc.startT1Aggregation(GI);
        _aggregate(false, 3, true); // all agree, so all three pay if the result is false
        tc.finalizeT1Aggregation(GI);

        DINTaskCoordinator.TierKind t1 = DINTaskCoordinator.TierKind.Tier1;
        vm.startPrank(auds[0]);
        token.approve(address(tc), type(uint256).max);
        tc.openDispute(GI, t1, 0);
        vm.stopPrank();
        _nextSeed();
        tc.lockDisputeSeed(GI, t1, 0);
        _leaveOnlyTheLastThree();
        _step("resolveDispute", VALIDATORS, abi.encodeCall(tc.resolveDispute, (GI, t1, 0, true)), 2_439_453);

        uint256 before = vm.snapshotState();
        uint256 burned = token.totalSupply();
        _step("settleRecomputation", 3, abi.encodeCall(tc.settleRecomputation, (GI, t1, 0, true)), 228_821);
        assertEq(burned - token.totalSupply(), 15 ether, "three people should have paid 10 each, half of it burned");
        vm.revertToState(before);

        for (uint256 k; k < 3; k++) {
            vm.prank(tc.reEvaluationAssignees(GI, t1, 0, k));
            stake.unstake(95 ether);
        }
        vm.warp(vm.getBlockTimestamp() + tc.resolutionWindow() + 1);
        _step("expireDispute", 3, abi.encodeCall(tc.expireDispute, (GI, t1, 0)), 214_600);
        assertEq(burned - token.totalSupply(), 15 ether, "three people should have paid 10 each, half of it burned");
    }

    // ── Any other size ───────────────────────────────────────────────────────

    /// forge-config: default.isolate = true
    function test_anySize() public {
        uint256 n = vm.envOr("N", uint256(0));
        vm.skip(n == 0);
        uint256[7] memory nothing;
        _round(n, Play(vm.envOr("PLAY", uint256(0))), nothing);
    }
}
