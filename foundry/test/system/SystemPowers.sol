// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DINTaskCoordinator} from "../../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";
import {DinValidatorStake} from "../../src/DinValidatorStake.sol";
import {DinCoordinator} from "../../src/DinCoordinator.sol";
import {DINModelRegistry} from "../../src/DINModelRegistry.sol";
import {DinFeeRouter, DinSplit, EthSplit} from "../../src/DinFeeRouter.sol";
import "../../src/DINShared.sol";
import {SystemPlayers} from "./SystemPlayers.sol";

/// @title Everything that only one party may do.
/// @notice Every function of the nine contracts that only an owner or another
///         contract may call, with the refusal a stranger must get. Jobs that
///         belong to a seat are tried in SystemHandler instead. When a contract gains a restricted function, add
///         it here. Not on the list: upgrades, which go through the proxies' own
///         admin contracts, and DinFairLaunchDistributor, which isn't part of
///         the network the deploy script sets up.
abstract contract SystemPowers is SystemPlayers {
    struct Power {
        address target;
        bytes data;
        bytes4 refusal;
        bool modelOwners; // the model owner may do this
    }

    bytes4 private constant NOT_OWNER = bytes4(keccak256("OwnableUnauthorizedAccount(address)"));

    Power[] private list;

    /// @dev Tries every power (or every `every`-th one, from `first`) as `who`.
    function _tryPowers(uint256 m, address who, uint256 first, uint256 every) internal returns (uint256 tried) {
        delete list;
        _coordinatorPowers(models[m].tc);
        _auditorPowers(models[m].ta);
        _stakePowers();
        _sharedPowers();
        _ownerships(m);
        for (uint256 i = first % every; i < list.length; i += every) {
            Power storage p = list[i];
            if (p.modelOwners && who == models[m].owner) continue;
            _mustFail(who, p.target, p.data, p.refusal, string.concat("R10: a stranger used power number ", vm.toString(i)));
            tried++;
        }
    }

    function _add(address target, bytes memory data, bytes4 refusal, bool modelOwners) private {
        list.push(Power(target, data, refusal, modelOwners));
    }

    /// @dev The strongest power of all: handing over a whole contract.
    function _ownerships(uint256 m) private {
        address[9] memory all = [
            address(models[m].tc),
            address(models[m].ta),
            address(stake),
            address(platform),
            address(token),
            address(treasury),
            address(router),
            address(emission),
            address(registry)
        ];
        for (uint256 i = 0; i < all.length; i++) {
            _add(all[i], abi.encodeWithSignature("transferOwnership(address)", outsider), NOT_OWNER, i < 2);
            _add(all[i], abi.encodeWithSignature("renounceOwnership()"), NOT_OWNER, i < 2);
        }
        _add(
            address(registry),
            abi.encodeCall(registry.requestManifestUpdate, (m, bytes32(uint256(1)))),
            DINModelRegistry.NotModelOwner.selector,
            true
        );
    }

    function _coordinatorPowers(DINTaskCoordinator tc) private {
        uint256 gi = tc.GI();
        address t = address(tc);
        string[24] memory phases = [
            "startGI",
            "startDINaggregatorsRegistration",
            "closeDINaggregatorsRegistration",
            "startDINauditorsRegistration",
            "closeDINauditorsRegistration",
            "startLMsubmissions",
            "closeLMsubmissions",
            "createAuditorsBatches",
            "startLMsubmissionsEvaluation",
            "startLMsubmissionsEvaluationReveal",
            "closeLMsubmissionsEvaluation",
            "autoCreateTier1AndTier2",
            "startT1Aggregation",
            "startT1AggregationReveal",
            "finalizeT1Aggregation",
            "startT2Aggregation",
            "startT2AggregationReveal",
            "finalizeT2Aggregation",
            "slashAuditors",
            "slashAggregators",
            "endGI",
            "releaseGIRegistrationSlots",
            "setNetworkFeeFloor",
            "setS2SlashFractionBps"
        ];
        for (uint256 i = 0; i < phases.length; i++) {
            _add(t, abi.encodeWithSignature(string.concat(phases[i], "(uint256)"), gi), NOT_OWNER, true);
        }
        _add(t, abi.encodeWithSignature("startGI(uint256,uint256)", gi + 1, 0), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setTestDataAssignedFlag, (gi, true)), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setTier2Score, (gi, 100)), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setDinToken, (outsider)), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setDisputeParams, (1, 1, 1, 1)), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setGenesisModelIpfsHash, (bytes32(uint256(1)))), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setDINTaskAuditorContract, (outsider)), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setDINTaskCoordinatorAsSlasher, ()), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.setDINTaskAuditorAsSlasher, ()), NOT_OWNER, true);
        DINTaskCoordinator.TierKind t1 = DINTaskCoordinator.TierKind.Tier1;
        _add(t, abi.encodeCall(tc.resolveDispute, (gi, t1, 0, true)), NOT_OWNER, true);
        _add(t, abi.encodeCall(tc.settleRecomputation, (gi, t1, 0, true)), NOT_OWNER, true);
    }

    function _auditorPowers(DINTaskAuditor ta) private {
        uint256 gi = models[0].tc.GI();
        address t = address(ta);
        bytes[] memory none = new bytes[](3);
        _add(t, abi.encodeCall(ta.setS3DeviationThreshold, (1)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.setS3SlashingEnabled, (false)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.setS1SlashFractionBps, (1)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.setDinToken, (outsider)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.setRewardSplit, (DINTaskAuditor.RewardSplit(10_000, 0, 0, 0))), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.assignAuditTestDataset, (gi, 0, hex"00", none, 0)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.reassignAuditTestDataset, (gi, 0, hex"00", none, 0)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.setDisputeBondAmount, (0)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.setDisputeWindowBlocks, (0)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.setDisputePenaltyBps, (0)), NOT_OWNER, true);
        _add(t, abi.encodeCall(ta.resolveTestDataDispute, (gi, 0, hex"00", 0)), NOT_OWNER, true);
        // Only the paired contract may do these, not even the model owner.
        bytes4 no = TA_NotTaskCoordinator.selector;
        _add(t, abi.encodeCall(ta.validateGIStart, (gi)), no, false);
        _add(t, abi.encodeCall(ta.updatePassScore, (0)), no, false);
        _add(t, abi.encodeCall(ta.decrementAuditorRegistrations, (gi)), no, false);
        _add(t, abi.encodeCall(ta.createAuditorsBatches, (gi, bytes32(uint256(1)))), no, false);
        _add(t, abi.encodeCall(ta.setTestDataAssignedFlag, (gi, true)), no, false);
        _add(t, abi.encodeCall(ta.finalizeEvaluation, (gi)), no, false);
        _add(t, abi.encodeCall(ta.slashAuditors, (gi)), no, false);
        _add(t, abi.encodeCall(ta.settleRewards, (gi, 1)), no, false);
    }

    function _stakePowers() private {
        address t = address(stake);
        address v = validators[0];
        bytes4 no = DinValidatorStake.NotSlasherContract.selector;
        _add(t, abi.encodeCall(stake.slash, (v, 1 ether, "x")), no, false);
        _add(t, abi.encodeCall(stake.slashPartial, (v, 1 ether, "x", 1)), no, false);
        _add(t, abi.encodeCall(stake.recordNoParticipation, (v, "x")), no, false);
        _add(t, abi.encodeCall(stake.jailValidator, (v, 1 days, "x")), no, false);
        _add(t, abi.encodeCall(stake.incrementActiveRegistration, (v)), no, false);
        _add(t, abi.encodeCall(stake.decrementActiveRegistration, (v)), no, false);
        no = DinValidatorStake.NotDINCoordinator.selector;
        _add(t, abi.encodeCall(stake.addSlasherContract, (outsider)), no, false);
        _add(t, abi.encodeCall(stake.removeSlasherContract, (address(models[0].tc))), no, false);
        _add(t, abi.encodeCall(stake.blacklistValidator, (v)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.unblacklistValidator, (v)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setMinStake, (1)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setUnbondingPeriod, (1)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setModelStakeBounds, (0, 0, 0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setMaxConcurrentRegistrationsPerStakeUnit, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setSlashTreasury, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setS5RecidivismParams, (1, 1, 1)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setS5GlobalParams, (0, 0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(stake.setS6NoParticipationThreshold, (1)), NOT_OWNER, false);
    }

    function _sharedPowers() private {
        address t = address(platform);
        _add(t, abi.encodeCall(platform.addSlasherContract, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.removeSlasherContract, (address(models[0].tc))), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.sweepFeesToRouter, ()), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.setMintCap, (1)), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.retireFaucet, ()), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.setFeeRouter, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.updateValidatorStakeContract, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.updateDinPerEth, (1)), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.setEmissionContract, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(platform.mintEmission, (outsider, 1)), DinCoordinator.UnauthorizedEmissionCaller.selector, false);

        t = address(token);
        _add(t, abi.encodeCall(token.mint, (outsider, 1 ether)), bytes4(keccak256("Unauthorized()")), false);
        _add(t, abi.encodeCall(token.setCoordinator, (outsider)), NOT_OWNER, false);

        t = address(treasury);
        _add(t, abi.encodeCall(treasury.withdrawERC20, (address(token), outsider, 0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(treasury.withdrawETH, (payable(outsider), 0)), NOT_OWNER, false);

        t = address(router);
        _add(t, abi.encodeCall(router.addFeeSource, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(router.removeFeeSource, (address(platform))), NOT_OWNER, false);
        _add(t, abi.encodeCall(router.setTreasury, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(router.setTreasuryBpsCeiling, (10_000)), NOT_OWNER, false);
        _add(t, abi.encodeCall(router.setDinSplit, (DinSplit(10_000, 0, 0, 0, 0))), NOT_OWNER, false);
        _add(t, abi.encodeCall(router.setEthSplit, (EthSplit(10_000, 0, 0, 0))), NOT_OWNER, false);
        _add(t, abi.encodeCall(router.routeFeeDIN, (validators[0], 1 ether)), DinFeeRouter.NotFeeSource.selector, false);
        _add(t, abi.encodeCall(router.routeFeeETH, (outsider)), DinFeeRouter.NotFeeSource.selector, false);

        t = address(emission);
        _add(t, abi.encodeCall(emission.setModelRegistry, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(emission.setEmissionParams, (1, 1, 1, 1)), NOT_OWNER, false);

        t = address(registry);
        _add(t, abi.encodeCall(registry.approveModel, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.rejectModel, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.approveManifestUpdate, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.rejectManifestUpdate, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.disableModel, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.enableModel, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.setFees, (0, 0, 0, 0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.setOpenSourceFee, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.setProprietaryFee, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.setOpenSourceUpdateFee, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.setProprietaryUpdateFee, (0)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.setFeeRouter, (outsider)), NOT_OWNER, false);
        _add(t, abi.encodeCall(registry.sweepFeesToRouter, ()), NOT_OWNER, false);
    }
}
