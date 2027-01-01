// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {TransparentUpgradeableProxy} from
    "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";

import {DinToken} from "../../src/DinToken.sol";
import {DinCoordinator} from "../../src/DinCoordinator.sol";
import {DinValidatorStake} from "../../src/DinValidatorStake.sol";
import {DINModelRegistry} from "../../src/DINModelRegistry.sol";
import {DinTreasury} from "../../src/DinTreasury.sol";
import {DinFeeRouter} from "../../src/DinFeeRouter.sol";
import {DinEmission} from "../../src/DinEmission.sol";
import {DINTaskCoordinator} from "../../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";

/// @title The whole network, set up once for the living test.
/// @notice All seven shared contracts, wired in the order and with the values
///         that script/DeployPlatform.s.sol uses, plus the steps a model owner
///         and the protocol representative take to bring in a model.
///
///         Two things differ from the script, both on purpose:
///         1. The proxies are created directly. The script's helper runs an
///            outside program to check upgrade safety, which these tests may
///            not do. UpgradeValidation.t.sol covers that check.
///         2. Issuance epochs last 1 round instead of 100, and there are 3
///            instead of 10, so that a game is long enough to see the amount
///            fall twice and then stop. IssuanceTest plays longer epochs.
abstract contract SystemBase is Test {
    DinTreasury internal treasury;
    DinToken internal token;
    DinFeeRouter internal router;
    DinCoordinator internal platform;
    DinValidatorStake internal stake;
    DINModelRegistry internal registry;
    DinEmission internal emission;

    /// @dev The protocol representative: owns every shared contract.
    address internal rep = makeAddr("representative");

    // The published starting values, written out here and not read back.
    uint256 internal constant MIN_STAKE = 10 ether;
    uint256 internal constant INZ_PER_ETH = 1_000_000;
    uint256 internal constant REGISTRATION_FEE = 0.000001 ether;
    uint256 internal constant EMISSION_PER_GI = 100 ether;
    uint256 internal constant EMISSION_DECAY_BPS = 8000;
    uint256 internal constant EMISSION_EPOCH_LENGTH = 1;
    uint256 internal constant EMISSION_MAX_EPOCHS = 3;

    function _proxy(address impl, bytes memory init) private returns (address) {
        return address(new TransparentUpgradeableProxy(impl, rep, init));
    }

    function _deployPlatform() internal {
        vm.startPrank(rep);
        treasury = DinTreasury(payable(_proxy(address(new DinTreasury()), abi.encodeCall(DinTreasury.initialize, ()))));
        token = DinToken(_proxy(address(new DinToken()), abi.encodeCall(DinToken.initialize, ())));
        router = DinFeeRouter(
            _proxy(
                address(new DinFeeRouter()),
                abi.encodeCall(DinFeeRouter.initialize, (address(token), address(treasury)))
            )
        );
        platform = DinCoordinator(
            _proxy(address(new DinCoordinator()), abi.encodeCall(DinCoordinator.initialize, (address(token))))
        );
        token.setCoordinator(address(platform));
        platform.setFeeRouter(address(router));
        router.addFeeSource(address(platform));
        stake = DinValidatorStake(
            _proxy(
                address(new DinValidatorStake()),
                abi.encodeCall(DinValidatorStake.initialize, (address(token), address(platform)))
            )
        );
        platform.updateValidatorStakeContract(address(stake));
        stake.setSlashTreasury(address(treasury));
        registry = DINModelRegistry(
            _proxy(address(new DINModelRegistry()), abi.encodeCall(DINModelRegistry.initialize, (address(stake))))
        );
        router.addFeeSource(address(registry));
        registry.setFeeRouter(address(router));
        emission = DinEmission(
            _proxy(
                address(new DinEmission()),
                abi.encodeCall(
                    DinEmission.initialize,
                    (
                        address(platform),
                        address(token),
                        address(registry),
                        EMISSION_PER_GI,
                        EMISSION_DECAY_BPS,
                        EMISSION_EPOCH_LENGTH,
                        EMISSION_MAX_EPOCHS
                    )
                )
            )
        );
        platform.setEmissionContract(address(emission));
        vm.stopPrank();
    }

    /// @dev Brings one model in the way a real owner does: deploy the pair, get
    ///      it authorized, register it, pay the fee, get it approved.
    function _deployModel(address owner) internal returns (DINTaskCoordinator tc, DINTaskAuditor ta) {
        uint256 modelId = registry.totalModels();
        vm.startPrank(owner);
        tc = new DINTaskCoordinator(address(stake), modelId);
        ta = new DINTaskAuditor(address(stake), address(tc), modelId, address(registry));
        tc.setDINTaskAuditorContract(address(ta));
        vm.stopPrank();

        vm.startPrank(rep);
        platform.addSlasherContract(address(tc));
        platform.addSlasherContract(address(ta));
        vm.stopPrank();

        // Overpays now and then: the change has to come back.
        uint256 change = modelId % 2 == 1 ? 1 ether : 0;
        vm.deal(owner, owner.balance + REGISTRATION_FEE + change);
        uint256 purse = owner.balance;
        vm.startPrank(owner);
        tc.setDINTaskCoordinatorAsSlasher();
        tc.setDINTaskAuditorAsSlasher();
        tc.setGenesisModelIpfsHash(keccak256(abi.encode("genesis", address(tc))));
        tc.setDinToken(address(token));
        ta.setDinToken(address(token));
        uint256 requestId = registry.requestModelRegistration{value: REGISTRATION_FEE + change}(
            keccak256(abi.encode("manifest", address(tc))), address(tc), address(ta), true
        );
        vm.stopPrank();
        assertEq(owner.balance, purse - REGISTRATION_FEE, "R1: the change was not given back");
        _mustFail(
            rep,
            address(registry),
            abi.encodeCall(registry.requestModelRegistration, (0, address(tc), address(ta), false)),
            DINModelRegistry.InsufficientFee.selector,
            "R1: a model got in without paying"
        );
        _tryTakingAModel(address(tc), address(ta));
        vm.prank(rep);
        registry.approveModel(requestId);
    }

    /// @dev Someone tries to register a model whose contracts aren't both theirs.
    function _tryTakingAModel(address tc, address ta) private {
        address thief = makeAddr("thief");
        vm.deal(thief, 1 ether);
        vm.prank(thief);
        DINTaskCoordinator own = new DINTaskCoordinator(address(stake), 0);
        vm.prank(rep);
        platform.addSlasherContract(address(own));
        vm.startPrank(thief);
        vm.expectRevert(DINModelRegistry.NotOwnerOfTaskCoordinator.selector);
        registry.requestModelRegistration{value: REGISTRATION_FEE}(0, tc, ta, true);
        vm.expectRevert(DINModelRegistry.NotOwnerOfTaskAuditor.selector);
        registry.requestModelRegistration{value: REGISTRATION_FEE}(0, address(own), ta, true);
        vm.stopPrank();
        vm.prank(rep);
        platform.removeSlasherContract(address(own));
        _mustFail(
            address(own),
            address(stake),
            abi.encodeCall(stake.slash, (thief, 1, "x")),
            DinValidatorStake.NotSlasherContract.selector,
            "R10: a contract kept a power that was taken away"
        );
    }

    /// @dev Buys INZ (called DIN in the code) from the test-network faucet.
    function _buy(address who, uint256 eth) internal returns (uint256 got) {
        vm.deal(who, who.balance + eth);
        got = eth * INZ_PER_ETH;
        vm.prank(who);
        platform.depositAndMint{value: eth}();
    }

    // ── Sealed answers ───────────────────────────────────────────────────────

    function _sealScore(uint256 score, bool vote, address who, uint256 gi, uint256 batch, uint256 model)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(score, vote, _salt(who), who, gi, batch, model));
    }

    function _sealResult(bytes32 result, address who, uint256 gi, bool tier2, uint256 batch)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(
            abi.encode(
                result,
                _salt(who),
                who,
                gi,
                tier2 ? DINTaskCoordinator.TierKind.Tier2 : DINTaskCoordinator.TierKind.Tier1,
                batch
            )
        );
    }

    function _salt(address who) internal pure returns (bytes32) {
        return keccak256(abi.encode("salt", who));
    }

    // ── Calls that must work, and calls that must not ────────────────────────

    function _must(address who, address target, bytes memory data, string memory why) internal {
        vm.prank(who);
        (bool ok, bytes memory ret) = target.call(data);
        if (!ok) fail(string.concat(why, " - refused with ", vm.toString(bytes32(ret.length >= 4 ? bytes4(ret) : bytes4(0)))));
    }

    function _mustFail(address who, address target, bytes memory data, bytes4 reason, string memory why) internal {
        vm.prank(who);
        (bool ok, bytes memory ret) = target.call(data);
        if (ok) fail(string.concat(why, " - but it was allowed"));
        if (bytes4(ret) != reason) {
            fail(string.concat(why, " - refused, but for another reason: ", vm.toString(bytes32(bytes4(ret)))));
        }
    }
}
