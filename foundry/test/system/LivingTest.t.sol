// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {console} from "forge-std/console.sol";
import {DinEmission} from "../../src/DinEmission.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";
import {SystemBase} from "./SystemBase.sol";
import {SystemHandler} from "./SystemHandler.sol";

/// @title The living test: the whole network, played at random.
/// @notice Developer/loop/system/RULES.md lists the rules in plain English.
///         When a rule breaks, the message starts with its number.
///
///         forge test --match-path 'test/system/*' --no-match-contract KnownBroken
contract LivingTest is Test {
    SystemHandler internal handler;

    function setUp() public {
        handler = new SystemHandler();
        targetContract(address(handler));
        bytes4[] memory moves = new bytes4[](8);
        moves[0] = SystemHandler.playRound.selector;
        moves[1] = SystemHandler.passTime.selector;
        moves[2] = SystemHandler.moveStake.selector;
        moves[3] = SystemHandler.collect.selector;
        moves[4] = SystemHandler.challengeResult.selector;
        moves[5] = SystemHandler.challengeTestData.selector;
        moves[6] = SystemHandler.housekeeping.selector;
        moves[7] = SystemHandler.breakRules.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: moves}));
    }

    /// forge-config: default.invariant.depth = 150
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_theRulesAlwaysHold() public view {
        handler.checkRules();
    }

    function afterInvariant() public {
        handler.windDown();
        handler.checkRules();
    }

    /// @notice Counts what happens in 60 games played with the same moves as
    ///         the random test. If rounds rarely finished, or a kind of trouble
    ///         never came up, the rules above would be holding for no reason.
    function test_mostRoundsReachTheEnd() public {
        vm.pauseGasMetering();
        uint256 games = vm.envOr("LIVING_GAMES", uint256(60));
        string[47] memory what = [
            "rounds started",
            "rounds finished",
            "rounds finished with a model",
            "rounds finished without a model (#431)",
            "round stuck for a known reason",
            "stuck: a batch did not answer (#222)",
            "stuck: final batch did not answer (#222)",
            "stuck: fewer than three accepted (#440)",
            "stuck: no update was scored (#440)",
            "stuck: too few auditors (#222)",
            "owner silent for a while",
            "honest majority scored an update",
            "a false result was accepted",
            "penalty: missed duty",
            "penalty: different result",
            "penalty: score far from the middle",
            "jailed for repeated misses",
            "back from jail",
            "asked to leave",
            "left with their stake",
            "paid",
            "second claim refused",
            "places given back",
            "issuance",
            "result challenged",
            "known unfair penalty: no two answers matched, and a cheat came first (#433)",
            "known unfair penalty: recount group had no way to answer (#181)",
            "false result proven",
            "test data challenge upheld",
            "seat theft refused",
            "copied answer refused",
            "late seal refused",
            "closed challenge stayed closed",
            "issuance in its last period",
            "issuance finished",
            "liked by most, but below the pass mark",
            "updates never scored: no batch for them (#466)",
            "accepted updates left out: no batch for them (#432)",
            "honest but absent: asked to leave, or part of the stake",
            "no penalty for the owner: the round was settled first",
            "swapping test data refused",
            "added stake while in jail",
            "added stake while leaving",
            "scoring another batch's update refused",
            "seat theft refused while answers are opened",
            "other rounds left alone",
            "an old seat was refused"
        ];
        uint256[20] memory outOfOrder;
        uint256[47] memory total;
        uint256 gamesWithAFullRound;
        uint256[3] memory rare;
        for (uint256 g = 0; g < games; g++) {
            uint256 before = vm.snapshotState();
            for (uint256 i = 0; i < 150; i++) {
                _move(uint256(keccak256(abi.encode("game", g, i))));
                if (i % 25 == 0) handler.checkRules();
            }
            handler.windDown();
            handler.checkRules();
            uint256[47] memory got;
            for (uint256 w = 0; w < what.length; w++) got[w] = handler.seen(what[w]);
            uint256[3] memory few = [
                handler.seen("stuck: too few aggregators (#222)"),
                handler.seen("challenge left open, bond locked (#181)"),
                handler.seen("known unfair penalty: two cheats agreed against one honest (#194)")
            ];
            uint256[20] memory refused;
            for (uint256 p = 0; p < 20; p++) {
                refused[p] = handler.seen(string.concat("step out of order refused: ", vm.toString(p)));
            }
            vm.revertToState(before);
            for (uint256 p = 0; p < 20; p++) outOfOrder[p] += refused[p];
            for (uint256 w = 0; w < 3; w++) rare[w] += few[w];
            for (uint256 w = 0; w < what.length; w++) total[w] += got[w];
            if (got[2] > 0) gamesWithAFullRound++;
        }
        console.log("rare, may be zero:");
        console.log("  stuck: too few aggregators (#222)", rare[0]);
        console.log("  challenge left open, bond locked (#181)", rare[1]);
        console.log("  known unfair penalty: two cheats agreed against one honest (#194)", rare[2]);
        console.log("games played                            ", games);
        console.log("games with at least one full round      ", gamesWithAFullRound);
        for (uint256 w = 0; w < what.length; w++) {
            console.log(string.concat("  ", what[w]), total[w]);
            assertGt(total[w], 0, string.concat("never happened: ", what[w]));
        }
        for (uint256 p = 0; p < 20; p++) {
            assertGt(outOfOrder[p], 0, string.concat("never tried out of order: step ", vm.toString(p)));
        }
        assertGe(gamesWithAFullRound * 100, games * 90, "too few games see a full round");
        assertGt(total[1] * 2, total[0], "most rounds never finish");
    }

    /// @notice Every restricted function refuses every kind of stranger, at the
    ///         start and in the middle of a game.
    function test_nobodyUsesAnothersPower() public {
        assertGt(handler.tryEveryPower(), 400);
        for (uint256 i = 0; i < 40; i++) handler.playRound(uint256(keccak256(abi.encode("powers", i))));
        handler.tryEveryPower();
        handler.checkRules();
    }

    function _move(uint256 seed) internal {
        uint256 kind = seed % 8;
        uint256 n = uint256(keccak256(abi.encode(seed)));
        if (kind == 0) handler.playRound(n);
        else if (kind == 1) handler.passTime(n);
        else if (kind == 2) handler.moveStake(n);
        else if (kind == 3) handler.collect(n);
        else if (kind == 4) handler.challengeResult(n);
        else if (kind == 5) handler.challengeTestData(n);
        else if (kind == 6) handler.housekeeping(n);
        else handler.breakRules(n);
    }
}

/// @title Issuance, from the first round to the last, with longer periods.
contract IssuanceTest is SystemBase {
    function test_issuanceFallsOnScheduleAndStops() public {
        _deployPlatform();
        vm.prank(rep);
        emission.setEmissionParams(EMISSION_PER_GI, EMISSION_DECAY_BPS, 3, 3);
        (, DINTaskAuditor ta) = _deployModel(makeAddr("modelOwner"));
        uint256 amount = 100 ether;
        uint256 total;
        for (uint256 gi = 1; gi <= 9; gi++) {
            if (gi == 4) amount = 80 ether;
            if (gi == 7) amount = 64 ether;
            assertEq(emission.fundGI(gi, address(ta)), amount, "R12: wrong amount");
            total += amount;
            assertEq(token.balanceOf(address(ta)), total, "R12: the issuance did not arrive");
        }
        vm.expectRevert(DinEmission.EmissionExhausted.selector);
        emission.fundGI(10, address(ta));
        assertEq(token.totalSupply(), total);
    }
}
