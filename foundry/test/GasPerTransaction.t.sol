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
///        This contract plays and measures; the tests are in the three below it.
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
///         RECORD=true N=250 PLAY=0 AUDITORS=90 AGGREGATORS=93 \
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
///         - Each number is compared with the one recorded below. More than 1%
///           off, or on the other side of the limit, means the contracts changed: measure again and update both
///           this file and the page.
abstract contract GasRound is Test {
    uint256 internal constant CAP = 16_777_216;
    uint256 internal constant BASE = 21_000;
    uint256 internal immutable auditorCount;
    uint256 internal immutable aggregatorCount;
    uint256 internal constant GI = 1;
    bytes32 internal constant SALT = "salt";

    /// @dev Who does something wrong in the round. In all but the first, people
    ///      also ask to leave once their work is done, which makes a penalty
    ///      dearer: it has to be taken from two pots.
    enum Play {
        EveryoneAnswers,
        AuditorsFirstMiss, // every auditor leaves out their last score; nobody has missed before
        AuditorsWorst, // the same, with the history in _giveHistory
        AuditorsWorstCheckOn, // the same, and the model owner has switched on setS3SlashingEnabled
        AggregatorsFirstFault, // in each batch one is missing and one has another result
        AggregatorsWorst // the same, with the history in _giveHistory
    }

    DinToken internal token;
    DinCoordinator internal platform;
    DinValidatorStake internal stake;
    DINTaskCoordinator internal tc;
    DINTaskAuditor internal ta;
    address internal secondModel = makeAddr("second model");
    address internal thirdModel = makeAddr("third model");
    address internal fourthModel = makeAddr("fourth model");

    address[] internal aggs;
    address[] internal auds;
    mapping(address => uint256) internal stakeBefore;

    constructor(uint256 auditors, uint256 aggregators) {
        auditorCount = auditors;
        aggregatorCount = aggregators;
    }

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
        platform.addSlasherContract(fourthModel);
        tc.setDINTaskCoordinatorAsSlasher();
        tc.setDINTaskAuditorAsSlasher();
        tc.setGenesisModelIpfsHash("genesis");
        tc.setDinToken(address(token));
        ta.setDinToken(address(token));

        platform.depositAndMint{value: 1 ether}();
        token.approve(address(ta), type(uint256).max);
        ta.depositRewards(GI, 1 ether);

        for (uint256 i; i < aggregatorCount; i++) aggs.push(_validator("aggregator", i));
        for (uint256 i; i < auditorCount; i++) auds.push(_validator("auditor", i));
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

    /// @dev The history that makes a miss the most expensive to punish, of those
    ///      we tried. Not a proof that none is worse. Everyone was jailed once
    ///      because of another model, came back after the week, and then missed
    ///      five times in other models within a week. They never missed in this
    ///      model, so its records about them are still empty and cost the most to
    ///      write. The next miss is the sixth, and they go to jail again.
    ///      The other models' contracts are impersonated; the rest really happens.
    function _giveHistory() private {
        for (uint256 i; i < auditorCount + aggregatorCount; i++) {
            for (uint256 k; k < 3; k++) _missElsewhere(_person(i), secondModel);
        }
        vm.warp(vm.getBlockTimestamp() + stake.s5JailDuration() + 1);
        for (uint256 i; i < auditorCount + aggregatorCount; i++) {
            vm.prank(_person(i));
            stake.reactivate();
            for (uint256 k; k < 5; k++) {
                _missElsewhere(_person(i), k < 2 ? secondModel : k < 4 ? thirdModel : fourthModel);
            }
        }
    }

    function _missElsewhere(address who, address model) private {
        vm.resetGasMetering();
        vm.prank(model);
        stake.slashPartial(who, 3 ether, "missed elsewhere", 1);
    }

    function _person(uint256 i) private view returns (address) {
        return i < auditorCount ? auds[i] : aggs[i - auditorCount];
    }

    /// @dev Asks for everything back but 1, so that a penalty takes from both pots.
    function _leave(address who) internal {
        uint256 all = stake.getStake(who);
        vm.prank(who);
        stake.unstake(all - 1 ether);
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
        assertApproxEqRel(measured, recorded, 0.01e18, string.concat(name, ": not the recorded number any more"));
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

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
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
        for (uint256 i; i < aggregatorCount; i++) {
            vm.prank(aggs[i]);
            tc.registerDINaggregator(GI);
        }
        tc.closeDINaggregatorsRegistration(GI);
        tc.startDINauditorsRegistration(GI);
        for (uint256 i; i < auditorCount; i++) {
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
        for (uint256 i; i < auditorCount - 3 * batches; i++) _leave(auds[i]);
        worst = _max(worst, _limitNeeded(address(this), address(tc), draw));
        vm.revertToState(before);
    }

    /// @dev A 125-byte sealed address of the test data, as the contract
    ///      describes it, and for each auditor a 72-byte
    ///      sealed key, as dincli makes them (auditor_batches.py).
    function _testData(uint256 b) internal view returns (bytes memory) {
        bytes[] memory keys = new bytes[](3);
        for (uint256 i; i < 3; i++) {
            keys[i] = abi.encodePacked(keccak256(abi.encode(b, i)), keccak256("key"), bytes8(keccak256("rest")));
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

    /// @dev Everyone seals all their scores, then opens them (or all but the last).
    function _score(bool refuse, bool leaveOutLast) internal {
        _sealOrOpen(refuse, false, false);
        tc.startLMsubmissionsEvaluationReveal(GI);
        _sealOrOpen(refuse, leaveOutLast, true);
    }

    function _sealOrOpen(bool refuse, bool leaveOutLast, bool open) internal {
        uint256 batches = ta.AuditorsBatchCount(GI);
        for (uint256 b; b < batches; b++) {
            vm.resetGasMetering();
            (, address[] memory seats, uint256[] memory models,) = ta.getAuditorsBatch(GI, b);
            uint256 last = models.length - (leaveOutLast ? 1 : 0);
            for (uint256 j; j < last; j++) {
                for (uint256 k; k < 3; k++) {
                    (uint256 score, bool vote) = _answer(refuse, k);
                    vm.prank(seats[k]);
                    if (open) {
                        ta.revealAuditScore(GI, b, models[j], score, vote, SALT);
                    } else {
                        bytes32 seal = keccak256(abi.encode(score, vote, SALT, seats[k], GI, b, models[j]));
                        ta.commitAuditScore(GI, b, models[j], seal);
                    }
                }
            }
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

    /// @dev Is anyone left for the final batch (T2)? Without one there is no new
    ///      model (#431). With 300 updates and 300 aggregators nobody is.
    function _hasT2() internal view returns (bool) {
        return 3 * tc.tier1BatchCount(GI) + 3 <= aggregatorCount;
    }

    /// @dev How many batches `n` updates get: one for every three, two left over
    ///      are enough for one more, and each needs three people.
    function _batchesFor(uint256 n, uint256 people) internal pure returns (uint256 batches) {
        batches = (n + 1) / 3;
        if (batches > people / 3) batches = people / 3;
    }

    /// @param recorded In order. EveryoneAnswers: draw the audit batches, confirm
    ///        the test data, close the evaluation, draw the aggregation batches,
    ///        close T1, close T2, give back places. Otherwise: punish.
    function _round(uint256 n, Play play, uint256[7] memory recorded) internal {
        bool measure = play == Play.EveryoneAnswers;
        bool auditorsMiss =
            play == Play.AuditorsFirstMiss || play == Play.AuditorsWorst || play == Play.AuditorsWorstCheckOn;
        bool aggregatorsMiss = play == Play.AggregatorsFirstFault || play == Play.AggregatorsWorst;
        bool history = !measure && play != Play.AuditorsFirstMiss && play != Play.AggregatorsFirstFault;

        if (history) _giveHistory();
        if (play == Play.AuditorsWorstCheckOn) ta.setS3SlashingEnabled(true); // off by default

        _registerAndSubmit(n);
        if (measure) _check("createAuditorsBatches", n, _drawLimit(_batchesFor(n, auditorCount)), recorded[0]);
        _take(abi.encodeCall(tc.createAuditorsBatches, (GI)));
        assertEq(ta.AuditorsBatchCount(GI), _batchesFor(n, auditorCount), "not the round this was meant to measure");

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
            uint256 accepted = _min(n, 3 * _batchesFor(n, auditorCount));
            assertEq(tc.tier1BatchCount(GI), _batchesFor(accepted, aggregatorCount), "not every update was accepted");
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

        for (uint256 i; i < auditorCount + aggregatorCount; i++) {
            if (!measure) _leave(_person(i));
            stakeBefore[_person(i)] = stake.slashableStakeOf(_person(i));
        }
        bytes memory punish = abi.encodeCall(tc.slashAuditors, (GI));
        string memory how = history ? ", worst" : ", first time";
        if (play == Play.AuditorsWorstCheckOn) how = ", worst, check on";
        if (auditorsMiss) _step(string.concat("slashAuditors", how), n, punish, recorded[0]);
        else tc.slashAuditors(GI);
        punish = abi.encodeCall(tc.slashAggregators, (GI));
        if (aggregatorsMiss) _step(string.concat("slashAggregators", how), n, punish, recorded[0]);
        else tc.slashAggregators(GI);
        _checkPunished(auditorsMiss, aggregatorsMiss, history);

        tc.endGI(GI);
        if (measure) {
            _step("releaseGIRegistrationSlots", n, abi.encodeCall(tc.releaseGIRegistrationSlots, (GI)), recorded[6]);
        }
    }

    /// @dev The punishing calls are only worth measuring if they punished.
    function _checkPunished(bool auditorsMiss, bool aggregatorsMiss, bool history) private view {
        uint256 punished;
        uint256 jailed;
        for (uint256 i; i < auditorCount + aggregatorCount; i++) {
            address who = _person(i);
            if (auditorsMiss ? i >= auditorCount : aggregatorsMiss ? i < auditorCount : true) continue;
            uint256 paid = stakeBefore[who] - stake.slashableStakeOf(who);
            if (paid > 0) punished++;
            if (stake.s5EscalationEpoch(who) == (history ? 2 : 1)) jailed++;
            if (auditorsMiss) assertTrue(paid == 0 || paid == (history ? 10 ether : 3 ether), "not the usual penalty");
        }
        uint256 auditBatches = ta.AuditorsBatchCount(GI);
        uint256 otherBatches = tc.tier1BatchCount(GI) + (_hasT2() ? 1 : 0);
        assertEq(punished, auditorsMiss ? 3 * auditBatches : aggregatorsMiss ? 2 * otherBatches : 0);
        assertEq(jailed, !history ? 0 : auditorsMiss ? 3 * auditBatches : otherBatches);
    }
}

/// @notice 300 of each: what MAX_REGISTERED_AUDITORS and _AGGREGATORS allow.
contract GasPerTransactionTest is GasRound {
    constructor() GasRound(vm.envOr("AUDITORS", uint256(300)), vm.envOr("AGGREGATORS", uint256(300))) {}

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
    function test_auditorsFirstMiss_00100() public {
        _round(100, Play.AuditorsFirstMiss, [uint256(14_117_187), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsFirstMiss_00500() public {
        _round(500, Play.AuditorsFirstMiss, [uint256(42_531_250), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsWorst_00100() public {
        _round(100, Play.AuditorsWorst, [uint256(18_281_250), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsWorst_00500() public {
        _round(500, Play.AuditorsWorst, [uint256(55_187_500), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsWorstCheckOn_00100() public {
        _round(100, Play.AuditorsWorstCheckOn, [uint256(19_218_750), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_auditorsWorstCheckOn_00500() public {
        _round(500, Play.AuditorsWorstCheckOn, [uint256(58_000_000), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsFirstFault_00100() public {
        _round(100, Play.AggregatorsFirstFault, [uint256(6_250_000), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsFirstFault_00500() public {
        _round(500, Play.AggregatorsFirstFault, [uint256(18_187_500), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsWorst_00100() public {
        _round(100, Play.AggregatorsWorst, [uint256(7_648_437), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_aggregatorsWorst_00500() public {
        _round(500, Play.AggregatorsWorst, [uint256(22_328_125), 0, 0, 0, 0, 0, 0]);
    }

    // ── The largest round that still fits with 300 auditors, and the next ─────

    /// forge-config: default.isolate = true
    function test_largest_drawingAuditBatches() public {
        uint256 before = vm.snapshotState();
        bytes memory draw = abi.encodeCall(tc.createAuditorsBatches, (GI));
        _registerAndSubmit(124);
        _check("createAuditorsBatches, everyone there", 124, _limitNeeded(address(this), address(tc), draw), 16_656_250);
        vm.revertToState(before);
        _registerAndSubmit(125);
        _check("createAuditorsBatches, everyone there", 125, _limitNeeded(address(this), address(tc), draw), 16_968_750);
        vm.revertToState(before);
        _registerAndSubmit(121);
        _check("createAuditorsBatches", 121, _drawLimit(_batchesFor(121, auditorCount)), 16_609_375);
        vm.revertToState(before);
        _registerAndSubmit(122);
        _check("createAuditorsBatches", 122, _drawLimit(_batchesFor(122, auditorCount)), 16_906_250);
    }

    /// @dev A draw that doesn't fit gets smaller when auditors leave.
    /// forge-config: default.isolate = true
    function test_drawFitsAgainWhenAuditorsLeave() public {
        _registerAndSubmit(500);
        for (uint256 i; i < 200; i++) _leave(auds[i]);
        bytes memory draw = abi.encodeCall(tc.createAuditorsBatches, (GI));
        _step("createAuditorsBatches, 200 auditors left", 500, draw, 14_581_250);
        assertEq(ta.AuditorsBatchCount(GI), 33);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsFirstMiss_00118() public {
        _round(118, Play.AuditorsFirstMiss, [uint256(16_656_250), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsFirstMiss_00119() public {
        _round(119, Play.AuditorsFirstMiss, [uint256(17_078_125), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsWorst_00091() public {
        _round(91, Play.AuditorsWorst, [uint256(16_640_625), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsWorst_00092() public {
        _round(92, Play.AuditorsWorst, [uint256(17_171_875), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsWorstCheckOn_00085() public {
        _round(85, Play.AuditorsWorstCheckOn, [uint256(16_328_125), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_largest_auditorsWorstCheckOn_00086() public {
        _round(86, Play.AuditorsWorstCheckOn, [uint256(16_875_000), 0, 0, 0, 0, 0, 0]);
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
            _leave(who);
        }
    }

    /// @dev New test data after a lost challenge. Dearest when the first data was
    ///      empty, because then nothing is overwritten. Changes nothing.
    function _reassignLimit() private returns (uint256 limit) {
        uint256 before = vm.snapshotState();
        ta.assignAuditTestDataset(GI, 0, "", new bytes[](3), "promise");
        (, address[] memory seats,,) = ta.getAuditorsBatch(GI, 0);
        vm.startPrank(seats[0]);
        token.approve(address(ta), type(uint256).max);
        ta.openTestDataDispute(GI, 0);
        vm.stopPrank();
        vm.roll(vm.getBlockNumber() + ta.disputeWindowBlocks() + 1);
        ta.closeExpiredDispute(GI, 0);
        bytes memory data = _testData(0);
        bytes4 reassign = ta.reassignAuditTestDataset.selector; // takes the same things
        for (uint256 i; i < 4; i++) data[i] = reassign[i];
        limit = _limitNeeded(address(this), address(ta), data);
        vm.revertToState(before);
    }

    /// forge-config: default.isolate = true
    function test_disputesAndSingleBatches() public {
        _registerAndSubmit(9);
        tc.createAuditorsBatches(GI);
        _check(
            "assignAuditTestDataset", 3, _limitNeeded(address(this), address(ta), _testData(0)), 499_027
        );
        _check("reassignAuditTestDataset", 3, _reassignLimit(), 480_862);
        _assignTestData();
        tc.setTestDataAssignedFlag(GI, true);
        tc.startLMsubmissionsEvaluation(GI);
        _sealOrOpen(false, false, false);
        tc.startLMsubmissionsEvaluationReveal(GI);

        // The first score of the round is the dearest: every counter is still empty.
        (, address[] memory seats, uint256[] memory models,) = ta.getAuditorsBatch(GI, 0);
        bytes memory reveal = abi.encodeCall(ta.revealAuditScore, (GI, 0, models[0], 99, true, SALT));
        _check("revealAuditScore", 3, _limitNeeded(seats[0], address(ta), reveal), 199_781);
        _sealOrOpen(false, false, true);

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
        _step("resolveDispute", aggregatorCount, abi.encodeCall(tc.resolveDispute, (GI, t1, 0, true)), 2_439_453);

        uint256 before = vm.snapshotState();
        uint256 burned = token.totalSupply();
        _step("settleRecomputation", 3, abi.encodeCall(tc.settleRecomputation, (GI, t1, 0, true)), 228_821);
        assertEq(burned - token.totalSupply(), 15 ether, "three people should have paid 10 each, half of it burned");
        vm.revertToState(before);

        for (uint256 k; k < 3; k++) {
            _leave(tc.reEvaluationAssignees(GI, t1, 0, k));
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

/// @notice The limit is reached with far fewer than 300 auditors too.
contract FewerAuditorsGasPerTransactionTest is GasRound {
    constructor() GasRound(135, 138) {}

    /// forge-config: default.isolate = true
    function test_135auditors_134updates() public {
        _registerAndSubmit(134);
        bytes memory draw = abi.encodeCall(tc.createAuditorsBatches, (GI));
        _check("createAuditorsBatches, 135 auditors", 134, _limitNeeded(address(this), address(tc), draw), 16_875_000);
    }
}

/// @notice An example of smaller caps with which everything fits, with room to
///         spare, and the round still ends with a model.
contract SmallerRoundGasPerTransactionTest is GasRound {
    constructor() GasRound(60, 75) {}

    /// forge-config: default.isolate = true
    function test_smaller_answered_01000() public {
        _round(
            1000,
            Play.EveryoneAnswers,
            [uint256(8_515_625), 92_284, 4_871_093, 9_085_937, 3_441_406, 209_820, 1_605_468]
        );
        (,, bool finalized, bytes32 model) = tc.getTier2Batch(GI, 0);
        assertTrue(finalized && model != 0, "the round ended without a model");
    }

    /// forge-config: default.isolate = true
    function test_smaller_auditorsWorstCheckOn_01000() public {
        _round(1000, Play.AuditorsWorstCheckOn, [uint256(11_687_500), 0, 0, 0, 0, 0, 0]);
    }

    /// forge-config: default.isolate = true
    function test_smaller_aggregatorsWorst_01000() public {
        _round(1000, Play.AggregatorsWorst, [uint256(4_757_812), 0, 0, 0, 0, 0, 0]);
    }
}
