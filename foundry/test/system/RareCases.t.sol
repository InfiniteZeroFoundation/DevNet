// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DINTaskCoordinator} from "../../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";
import {DinValidatorStake} from "../../src/DinValidatorStake.sol";
import {DinCoordinator} from "../../src/DinCoordinator.sol";
import {DINModelRegistry} from "../../src/DINModelRegistry.sol";
import {DinEmission} from "../../src/DinEmission.sol";
import {DinTreasury} from "../../src/DinTreasury.sol";
import {DinFeeRouter, EthSplit} from "../../src/DinFeeRouter.sol";
import "../../src/DINShared.sol";
import {HandPlayed} from "./KnownBroken.t.sol";

/// @title Cases the random game reaches rarely or never, played by hand.
/// @notice Each one is here because a bug planted in a scratch copy got past the
///         random game, or was only caught by luck. The rule numbers are those
///         of Developer/loop/system/RULES.md.
contract RareCasesTest is HandPlayed {
    uint256 internal constant MISS = 3 ether; // 30% of the minimum stake

    function _rich(string memory name) internal returns (address v) {
        v = _validator(name, 0);
        vm.prank(v);
        stake.stake(20 * MIN_STAKE);
    }

    function _miss(address v, address by, uint256 gi) internal {
        vm.prank(by);
        stake.slashPartial(v, MISS, "missed", gi);
    }

    // ── R4: how missed duties add up ─────────────────────────────────────────

    /// @dev After a jail the count starts again, for every contract. Two old
    ///      misses don't count toward the next jail, and three new ones do.
    function test_missesStartAgainAfterAJail() public {
        address v = _rich("unlucky");
        uint256 left = 21 * MIN_STAKE;
        _miss(v, address(ta), 1);
        _miss(v, address(ta), 1);
        _miss(v, address(tc), 1);
        _miss(v, address(tc), 1);
        left -= 4 * MISS;
        assertEq(stake.slashableStakeOf(v), left);
        assertTrue(stake.isValidatorActive(v), "R4: jailed too early");
        _miss(v, address(tc), 1);
        left -= MIN_STAKE;
        assertEq(stake.slashableStakeOf(v), left, "R4: the third miss costs the minimum stake");
        assertFalse(stake.isValidatorActive(v), "R4: three misses, and no jail");
        vm.warp(vm.getBlockTimestamp() + 7 days);
        vm.prank(v);
        stake.reactivate();

        _miss(v, address(ta), 2);
        _miss(v, address(ta), 2);
        left -= 2 * MISS;
        assertEq(stake.slashableStakeOf(v), left, "R4: misses from before the jail were counted again");
        assertTrue(stake.isValidatorActive(v), "R4: misses from before the jail were counted again");
        _miss(v, address(ta), 2);
        left -= MIN_STAKE;
        assertEq(stake.slashableStakeOf(v), left, "R4: new misses don't add up after a jail");
        assertFalse(stake.isValidatorActive(v), "R4: new misses don't add up after a jail");
    }

    /// @dev A score exactly at the limit is still allowed. One past it isn't.
    function test_aScoreAtTheLimitIsNotPunished() public {
        vm.prank(owner);
        ta.setS3SlashingEnabled(true);
        _toScoring(6, 3);
        (, address[] memory who, uint256[] memory idx,) = ta.getAuditorsBatch(1, 0);
        uint256[3] memory score = [uint256(90), 50, 91]; // the middle is 90, the limit 40
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 i = 0; i < 3; i++) {
                for (uint256 j = 0; j < idx.length; j++) {
                    vm.prank(who[i]);
                    if (pass == 0) {
                        ta.commitAuditScore(1, 0, idx[j], _sealScore(score[i], true, who[i], 1, 0, idx[j]));
                    } else {
                        ta.revealAuditScore(1, 0, idx[j], score[i], true, _salt(who[i]));
                    }
                }
            }
            if (pass == 0) _owner("startLMsubmissionsEvaluationReveal(uint256)");
        }
        _owner("closeLMsubmissionsEvaluation(uint256)");
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAggSeed(1);
        _owner("autoCreateTier1AndTier2(uint256)");
        _owner("startT1Aggregation(uint256)");
        _combineT1(0, _all(TRUE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        _combineT2(3);
        _owner("finalizeT2Aggregation(uint256)");
        _owner("slashAuditors(uint256)");
        assertEq(stake.slashableStakeOf(who[1]), MIN_STAKE, "R4: punished for a score at the limit");
    }

    // ── R2: who may work, and whose stake is whose ───────────────────────────

    /// @dev Neither a penalty nor more stake lets anyone out of jail early.
    function test_nothingEndsAJailEarly() public {
        address v = _rich("jailbird");
        vm.prank(address(tc));
        stake.jailValidator(v, 7 days, "x");
        vm.prank(address(tc));
        stake.slash(v, MIN_STAKE, "x");
        assertFalse(stake.isValidatorActive(v), "R2: a penalty ended a jail");
        vm.prank(v);
        stake.stake(MIN_STAKE);
        assertFalse(stake.isValidatorActive(v), "R2: more stake ended a jail");
        vm.warp(vm.getBlockTimestamp() + 7 days);
        vm.prank(v);
        stake.reactivate();
        assertTrue(stake.isValidatorActive(v), "R2: could not come back after jail");
    }

    /// @dev Someone who adds stake on the way out is still on the way out.
    function test_leavingMeansNoWork() public {
        address v = _validator("leaver", 0);
        vm.startPrank(v);
        stake.unstake(MIN_STAKE);
        stake.stake(MIN_STAKE);
        vm.stopPrank();
        assertFalse(stake.isValidatorActive(v), "R2: working while leaving");
    }

    /// @dev A ban by the representative freezes the stake until it is lifted.
    function test_aBanFreezesTheStake() public {
        address v = _rich("banned");
        vm.prank(v);
        stake.unstake(MIN_STAKE);
        vm.warp(vm.getBlockTimestamp() + 7 days);
        vm.prank(rep);
        stake.blacklistValidator(v);
        assertFalse(stake.isValidatorActive(v), "R2: a banned person may work");
        bytes4 no = DinValidatorStake.ValidatorIsBlacklisted.selector;
        _mustFail(v, address(stake), abi.encodeCall(stake.claimUnstaked, ()), no, "R2: banned stake was taken out");
        _mustFail(v, address(stake), abi.encodeCall(stake.unstake, (1)), no, "R2: banned stake was taken out");
        _mustFail(v, address(stake), abi.encodeCall(stake.stake, (MIN_STAKE)), no, "R2: a banned person staked");
        vm.prank(rep);
        stake.unblacklistValidator(v);
        vm.prank(v);
        stake.claimUnstaked();
        assertEq(stake.slashableStakeOf(v), 20 * MIN_STAKE, "R2: wrong stake after a ban");
    }

    // ── R1: money in the shared contracts ────────────────────────────────────

    /// @dev Both kinds of money leave the treasury for the person named, in the
    ///      amount named.
    function test_treasuryPaysWhoItShould() public {
        address payable to = payable(makeAddr("payee"));
        vm.deal(address(treasury), 3 ether);
        address giver = makeAddr("giver");
        _buy(giver, 0.001 ether);
        vm.prank(giver);
        token.transfer(address(treasury), 500 ether);
        vm.startPrank(rep);
        treasury.withdrawETH(to, 1 ether);
        treasury.withdrawERC20(address(token), to, 200 ether);
        vm.expectRevert(DinTreasury.InsufficientBalance.selector);
        treasury.withdrawETH(to, 2 ether + 1);
        vm.stopPrank();
        assertEq(to.balance, 1 ether, "R1: wrong ETH paid by the treasury");
        assertEq(address(treasury).balance, 2 ether, "R1: wrong ETH left in the treasury");
        assertEq(token.balanceOf(to), 200 ether, "R1: wrong INZ paid by the treasury");
        assertEq(token.balanceOf(address(treasury)), 300 ether, "R1: wrong INZ left in the treasury");
    }

    /// @dev A model that isn't open source pays ten times as much. Changes to a
    ///      model's papers cost a tenth of its own fee, and reach that model only.
    function test_registryFeesAndPapers() public {
        uint256 had = address(registry).balance;
        (DINTaskCoordinator c, DINTaskAuditor a) = _pair();
        vm.deal(owner, 1 ether);
        bytes memory ask = abi.encodeCall(registry.requestModelRegistration, (bytes32(uint256(7)), address(c), address(a), false));
        vm.prank(owner);
        (bool cheap,) = address(registry).call{value: REGISTRATION_FEE * 10 - 1}(ask);
        assertFalse(cheap, "R1: a closed model paid too little");
        vm.startPrank(owner);
        uint256 first = registry.requestModelRegistration{value: REGISTRATION_FEE * 10}(
            bytes32(uint256(7)), address(c), address(a), false
        );
        uint256 second = registry.requestModelRegistration{value: REGISTRATION_FEE}(
            bytes32(uint256(8)), address(c), address(a), true
        );
        vm.stopPrank();
        assertEq(owner.balance, 1 ether - REGISTRATION_FEE * 11, "R1: wrong fee for a model");

        // R12: issuance is only for a model that has been approved.
        _mustFail(
            owner,
            address(emission),
            abi.encodeCall(emission.fundGI, (1, address(a))),
            DinEmission.UnregisteredTaskAuditor.selector,
            "R12: issuance went to a model nobody approved"
        );
        vm.startPrank(rep);
        registry.approveModel(first);
        vm.expectRevert(DINModelRegistry.TaskCoordinatorAlreadyRegistered.selector);
        registry.approveModel(second);
        registry.rejectModel(second);
        vm.stopPrank();

        uint256 purse = owner.balance;
        vm.prank(owner);
        uint256 update = registry.requestManifestUpdate{value: 0.5 ether}(1, bytes32(uint256(9)));
        assertEq(owner.balance, purse - REGISTRATION_FEE, "R1: the change was not given back");
        assertEq(_papers(1), bytes32(uint256(7)), "R10: papers changed without approval");
        bytes32 other = _papers(0);
        vm.prank(rep);
        registry.approveManifestUpdate(update);
        assertEq(_papers(1), bytes32(uint256(9)), "R10: the wrong model's papers changed");
        assertEq(_papers(0), other, "R10: the wrong model's papers changed");
        assertEq(address(registry).balance, had + REGISTRATION_FEE * 12, "R1: the registry's ETH is wrong");
    }

    function _papers(uint256 m) internal view returns (bytes32 cid) {
        (,, cid,,,) = registry.getModel(m);
    }

    function _pair() internal returns (DINTaskCoordinator c, DINTaskAuditor a) {
        vm.startPrank(owner);
        c = new DINTaskCoordinator(address(stake), 1);
        a = new DINTaskAuditor(address(stake), address(c), 1, address(registry));
        vm.stopPrank();
        vm.startPrank(rep);
        platform.addSlasherContract(address(c));
        platform.addSlasherContract(address(a));
        vm.stopPrank();
    }

    /// @dev The limit on new INZ counts everything ever made, not one purchase.
    function test_theLimitOnNewInzIsForEveryoneTogether() public {
        uint256 made = platform.totalMinted();
        vm.prank(rep);
        platform.setMintCap(made + 1000 ether);
        address buyer = makeAddr("buyer");
        _buy(buyer, 0.0006 ether);
        vm.deal(buyer, 1 ether);
        vm.expectRevert(DinCoordinator.MintCapExceeded.selector);
        vm.prank(buyer);
        platform.depositAndMint{value: 0.0006 ether}();
        _buy(buyer, 0.0004 ether);
        assertEq(platform.totalMinted(), made + 1000 ether, "R1: the count of INZ made is wrong");
    }

    /// @dev The treasury's part of the fees has a ceiling.
    function test_theTreasurysPartHasACeiling() public {
        uint256 max = router.treasuryBpsCeiling();
        vm.startPrank(rep);
        vm.expectRevert(DinFeeRouter.TreasuryCutExceedsCeiling.selector);
        router.setEthSplit(EthSplit(uint16(10_000 - max - 1), uint16(max + 1), 0, 0));
        vm.stopPrank();
    }

    // ── R12 ──────────────────────────────────────────────────────────────────

    /// @dev What the contract says it will issue is what the schedule says.
    function test_theAnnouncedScheduleIsTheRealOne() public view {
        assertEq(emission.emissionAtEpoch(0), 100 ether, "R12: the announced schedule is wrong");
        assertEq(emission.emissionAtEpoch(1), 80 ether, "R12: the announced schedule is wrong");
        assertEq(emission.emissionAtEpoch(2), 64 ether, "R12: the announced schedule is wrong");
        assertEq(emission.emissionAtEpoch(3), 0, "R12: the announced schedule is wrong");
    }
}
