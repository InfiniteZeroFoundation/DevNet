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

    /// @dev One batch scores three updates. Seat i gives score[i] to the first
    ///      answers[i] of them. Then the round goes on to the auditors' penalties.
    function _scoresAndPenalties(uint256[3] memory score, uint256[3] memory answers)
        internal
        returns (address[] memory who)
    {
        vm.prank(owner);
        ta.setS3SlashingEnabled(true);
        _toScoring(6, 3);
        uint256[] memory idx;
        (, who, idx,) = ta.getAuditorsBatch(1, 0);
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 i = 0; i < 3; i++) {
                for (uint256 j = 0; j < answers[i]; j++) {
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
    }

    /// @dev A score exactly at the limit is still allowed.
    function test_aScoreAtTheLimitIsNotPunished() public {
        // The middle is 90, and the limit 40.
        address[] memory who = _scoresAndPenalties([uint256(90), 50, 91], [uint256(3), 3, 3]);
        assertEq(stake.slashableStakeOf(who[1]), MIN_STAKE, "R4: punished for a score at the limit");
    }

    /// @dev A score far from the middle and a missed one: only the miss is charged.
    function test_twoFaultsInOneBatchAreChargedOnce() public {
        address[] memory who = _scoresAndPenalties([uint256(0), 90, 90], [uint256(1), 3, 3]);
        assertEq(stake.slashableStakeOf(who[0]), MIN_STAKE - MISS, "R4: one batch, punished twice");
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

    /// @dev Lifting a ban doesn't end a jail that is still running.
    function test_aLiftedBanDoesNotEndAJail() public {
        address v = _rich("both");
        vm.prank(address(tc));
        stake.jailValidator(v, 7 days, "x");
        vm.startPrank(rep);
        stake.blacklistValidator(v);
        stake.unblacklistValidator(v);
        vm.stopPrank();
        assertFalse(stake.isValidatorActive(v), "R2: a lifted ban ended a jail");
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

    // ── R1: bonds ────────────────────────────────────────────────────────────

    /// @dev One person wins two challenges and collects both bonds at once.
    function test_twoWonChallengesGiveTwoBondsBack() public {
        _toCombining(9, 6);
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 b = 0; b < 2; b++) {
                (, address[] memory who,,,) = tc.getTier1Batch(1, b);
                for (uint256 i = 0; i < 3; i++) {
                    vm.prank(who[i]);
                    if (pass == 0) tc.commitT1Aggregation(1, b, _sealResult(FALSE_RESULT, who[i], 1, false, b));
                    else tc.revealT1Aggregation(1, b, FALSE_RESULT, _salt(who[i]));
                }
            }
            if (pass == 0) _owner("startT1AggregationReveal(uint256)");
        }
        _owner("finalizeT1Aggregation(uint256)");
        address c = _validator("challenger", 0);
        uint256 had = token.balanceOf(c);
        DINTaskCoordinator.TierKind t = DINTaskCoordinator.TierKind.Tier1;
        for (uint256 b = 0; b < 2; b++) {
            vm.prank(c);
            tc.openDispute(1, t, b);
        }
        vm.roll(vm.getBlockNumber() + 8);
        for (uint256 b = 0; b < 2; b++) {
            tc.lockDisputeSeed(1, t, b);
            _rule(abi.encodeCall(tc.resolveDispute, (1, t, b, true)));
            _rule(abi.encodeCall(tc.settleRecomputation, (1, t, b, true)));
        }
        vm.prank(c);
        tc.claimDisputeBond();
        assertEq(token.balanceOf(c), had, "R1: a bond went missing");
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
        vm.expectRevert(DINModelRegistry.AlreadyProcessed.selector);
        registry.approveModel(second);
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

        // A stopped model's papers stay as they are.
        vm.prank(owner);
        uint256 waiting = registry.requestManifestUpdate{value: REGISTRATION_FEE}(1, bytes32(uint256(10)));
        vm.prank(rep);
        registry.disableModel(1);
        _mustFail(
            rep,
            address(registry),
            abi.encodeCall(registry.approveManifestUpdate, (waiting)),
            DINModelRegistry.ModelIsDisabled.selector,
            "R10: a stopped model got new papers"
        );
        _mustFail(
            owner,
            address(registry),
            abi.encodeCall(registry.requestManifestUpdate, (1, bytes32(uint256(10)))),
            DINModelRegistry.ModelIsDisabled.selector,
            "R10: a stopped model got new papers"
        );
    }

    /// @dev Someone who has handed a contract over can't have it registered as theirs.
    function test_aModelThatChangedHandsIsNotApproved() public {
        vm.deal(owner, 1 ether);
        for (uint256 i = 0; i < 2; i++) {
            (DINTaskCoordinator c, DINTaskAuditor a) = _pair();
            vm.startPrank(owner);
            uint256 id = registry.requestModelRegistration{value: REGISTRATION_FEE}(0, address(c), address(a), true);
            if (i == 0) c.transferOwnership(makeAddr("buyer"));
            else a.transferOwnership(makeAddr("buyer"));
            vm.stopPrank();
            _mustFail(
                rep,
                address(registry),
                abi.encodeCall(registry.approveModel, (id)),
                i == 0
                    ? DINModelRegistry.CoordinatorOwnershipChanged.selector
                    : DINModelRegistry.AuditorOwnershipChanged.selector,
                "R10: a model was approved for someone who no longer owns it"
            );
        }
    }

    /// @dev Setting up waits until the representative has authorized each contract.
    function test_settingUpNeedsAuthorization() public {
        vm.startPrank(owner);
        DINTaskCoordinator c = new DINTaskCoordinator(address(stake), 1);
        DINTaskAuditor a = new DINTaskAuditor(address(stake), address(c), 1, address(registry));
        c.setDINTaskAuditorContract(address(a));
        vm.stopPrank();
        string memory why = "R10: a model went on without being authorized";
        bytes memory first = abi.encodeCall(c.setDINTaskCoordinatorAsSlasher, ());
        bytes memory second = abi.encodeCall(c.setDINTaskAuditorAsSlasher, ());
        _mustFail(owner, address(c), first, TC_CoordinatorIsNotSlasher.selector, why);
        vm.prank(rep);
        platform.addSlasherContract(address(c));
        _must(owner, address(c), first, "R5: an authorized contract was refused");
        _mustFail(owner, address(c), second, TC_AuditorIsNotSlasher.selector, why);
    }

    /// @dev Three auditors sign up and one leaves before the draw.
    function test_noBatchWhenOneOfThreeAuditorsLeft() public {
        _owner("startDINaggregatorsRegistration(uint256)");
        _owner("closeDINaggregatorsRegistration(uint256)");
        _owner("startDINauditorsRegistration(uint256)");
        for (uint256 i = 0; i < 3; i++) {
            auds.push(_validator("auditor", i));
            vm.prank(auds[i]);
            ta.registerDINAuditor(1);
        }
        _owner("closeDINauditorsRegistration(uint256)");
        _owner("startLMsubmissions(uint256)");
        for (uint256 i = 0; i < 3; i++) {
            vm.prank(makeAddr(string.concat("client", vm.toString(i))));
            ta.submitLocalModel(keccak256(abi.encode(i)), 1);
        }
        _owner("closeLMsubmissions(uint256)");
        vm.prank(auds[0]);
        stake.unstake(MIN_STAKE);
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAuditSeed(1);
        _mustFail(
            owner,
            address(tc),
            abi.encodeCall(tc.createAuditorsBatches, (1)),
            TA_NotEnoughAuditors.selector,
            "R9: a batch without auditors"
        );
    }

    /// @dev An empty seal is refused, for scores and for both kinds of results.
    function test_anEmptySealIsRefused() public {
        _toScoring(6, 3);
        (, address[] memory who, uint256[] memory idx,) = ta.getAuditorsBatch(1, 0);
        _mustFail(
            who[0],
            address(ta),
            abi.encodeCall(ta.commitAuditScore, (1, 0, idx[0], 0)),
            TA_EmptyCommitHash.selector,
            "R10: an empty seal was accepted"
        );
        _score(address(0));
        vm.roll(vm.getBlockNumber() + 8);
        tc.lockAggSeed(1);
        _owner("autoCreateTier1AndTier2(uint256)");
        _owner("startT1Aggregation(uint256)");
        (, who,,,) = tc.getTier1Batch(1, 0);
        _mustFail(
            who[0],
            address(tc),
            abi.encodeCall(tc.commitT1Aggregation, (1, 0, 0)),
            TC_T1EmptyCommitHash.selector,
            "R10: an empty seal was accepted"
        );
        _combineT1(0, _all(TRUE_RESULT));
        _owner("finalizeT1Aggregation(uint256)");
        _owner("startT2Aggregation(uint256)");
        (, who,,) = tc.getTier2Batch(1, 0);
        _mustFail(
            who[0],
            address(tc),
            abi.encodeCall(tc.commitT2Aggregation, (1, 0, 0)),
            TC_T2EmptyCommitHash.selector,
            "R10: an empty seal was accepted"
        );
    }

    /// @dev A model is stopped by its number in the registry, whatever number
    ///      its owner typed in when deploying it.
    function test_aStoppedModelIsStoppedUnderItsRealNumber() public {
        vm.startPrank(owner);
        DINTaskCoordinator c = new DINTaskCoordinator(address(stake), 999);
        DINTaskAuditor a = new DINTaskAuditor(address(stake), address(c), 999, address(registry));
        c.setDINTaskAuditorContract(address(a));
        vm.stopPrank();
        vm.startPrank(rep);
        platform.addSlasherContract(address(c));
        platform.addSlasherContract(address(a));
        vm.stopPrank();
        vm.deal(owner, 1 ether);
        vm.startPrank(owner);
        c.setDINTaskCoordinatorAsSlasher();
        c.setDINTaskAuditorAsSlasher();
        c.setGenesisModelIpfsHash(bytes32(uint256(1)));
        a.setDinToken(address(token));
        uint256 id = registry.requestModelRegistration{value: REGISTRATION_FEE}(
            bytes32(uint256(1)), address(c), address(a), true
        );
        token.approve(address(a), 1 ether);
        vm.stopPrank();
        vm.prank(rep);
        registry.approveModel(id);
        vm.prank(owner);
        a.depositRewards(1, 1 ether);
        vm.prank(rep);
        registry.disableModel(1);
        _mustFail(
            owner,
            address(c),
            abi.encodeWithSignature("startGI(uint256)", 1),
            TA_ModelDisabled.selector,
            "R10: a stopped model started a round"
        );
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
        _mustFail(
            rep,
            address(emission),
            abi.encodeCall(emission.fundGI, (2, address(ta))),
            DinCoordinator.MintCapExceeded.selector,
            "R1: issuance went past the limit"
        );
    }

    /// @dev Once the test-network faucet is closed, nobody can buy from it.
    function test_aClosedFaucetStaysClosed() public {
        vm.prank(rep);
        platform.retireFaucet();
        address buyer = makeAddr("buyer");
        vm.deal(buyer, 1 ether);
        vm.expectRevert(DinCoordinator.FaucetRetired.selector);
        vm.prank(buyer);
        platform.depositAndMint{value: 1 ether}();
    }

    /// @dev A contract taken off the router's list can't send fees through it.
    function test_aRemovedFeeSourceIsRefused() public {
        vm.prank(rep);
        router.removeFeeSource(address(platform));
        _mustFail(
            address(platform),
            address(router),
            abi.encodeCall(router.routeFeeETH, (address(platform))),
            DinFeeRouter.NotFeeSource.selector,
            "R10: a contract kept a power that was taken away"
        );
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
