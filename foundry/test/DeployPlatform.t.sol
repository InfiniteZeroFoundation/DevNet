// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {Upgrades, Options} from "@openzeppelin/foundry-upgrades/Upgrades.sol";

import {DinToken} from "../src/DinToken.sol";
import {DinCoordinator} from "../src/DinCoordinator.sol";
import {DinValidatorStake} from "../src/DinValidatorStake.sol";
import {DINModelRegistry} from "../src/DINModelRegistry.sol";
import {DinTreasury} from "../src/DinTreasury.sol";
import {DinFeeRouter} from "../src/DinFeeRouter.sol";
import {EnabledModelRegistry} from "./utils/EnabledModelRegistry.sol";
import {DINTaskAuditor} from "../src/DINTaskAuditor.sol";
import {DINTaskCoordinator} from "../src/DINTaskCoordinator.sol";
import {TA_InvalidSlashFraction, TC_InvalidSlashFraction} from "../src/DINShared.sol";
import {PR146SlashingRegressionTest} from "./PR146SlashingRegression.t.sol";

import {DinTokenV2} from "../src/upgrade/DinTokenV2.sol";
import {DinCoordinatorV2} from "../src/upgrade/DinCoordinatorV2.sol";
import {DinValidatorStakeV2} from "../src/upgrade/DinValidatorStakeV2.sol";
import {DINModelRegistryV2} from "../src/upgrade/DINModelRegistryV2.sol";

interface IOwnable {
    function owner() external view returns (address);
}

/// @dev Minimal ownable stub used as a stand-in for DINTaskCoordinator /
///      DINTaskAuditor in tests that call requestModelRegistration, which
///      verifies IOwnable(taskCoordinator).owner() == msg.sender.
contract MockTaskContract {
    address private _owner;

    constructor(address owner_) {
        _owner = owner_;
    }

    function owner() external view returns (address) {
        return _owner;
    }
}

// ─── Shared platform fixture ──────────────────────────────────────────────────

struct Platform {
    address deployer;
    address user;
    address other;
    DinToken dinToken;
    DinCoordinator dinCoordinator;
    DinValidatorStake dinValidatorStake;
    DINModelRegistry dinModelRegistry;
    DinTreasury dinTreasury;
    DinFeeRouter dinFeeRouter;
}

/// @dev Base contract providing deployPlatform() and mintDin() helpers.
///      All test contracts inherit from this so they share the cheatcode VM.
abstract contract PlatformTest is Test {
    address internal constant USER = address(0xBEEF);
    address internal constant OTHER = address(0xCAFE);

    function _deployPlatform() internal returns (Platform memory p) {
        p.deployer = address(this);
        p.user = USER;
        p.other = OTHER;

        // Store addresses directly in struct fields — no intermediate locals — to
        // avoid Yul stack-too-deep in the combined compilation unit.

        // Step 1: DinTreasury
        p.dinTreasury = DinTreasury(payable(Upgrades.deployTransparentProxy(
            "DinTreasury.sol:DinTreasury", address(this), abi.encodeCall(DinTreasury.initialize, ())
        )));

        // Step 2: DinToken
        p.dinToken = DinToken(Upgrades.deployTransparentProxy(
            "DinToken.sol:DinToken", address(this), abi.encodeCall(DinToken.initialize, ())
        ));

        // Step 3: DinFeeRouter
        p.dinFeeRouter = DinFeeRouter(Upgrades.deployTransparentProxy(
            "DinFeeRouter.sol:DinFeeRouter", address(this),
            abi.encodeCall(DinFeeRouter.initialize, (address(p.dinToken), address(p.dinTreasury)))
        ));

        // Step 4: DinCoordinator
        p.dinCoordinator = DinCoordinator(payable(Upgrades.deployTransparentProxy(
            "DinCoordinator.sol:DinCoordinator", address(this),
            abi.encodeCall(DinCoordinator.initialize, (address(p.dinToken)))
        )));

        // Step 5: wire DinToken → DinCoordinator (one-shot)
        p.dinToken.setCoordinator(address(p.dinCoordinator));

        // Step 6: wire DinCoordinator → DinFeeRouter, authorise it as a fee source
        //         (used by sweepFeesToRouter(), not per-request routing)
        p.dinCoordinator.setFeeRouter(address(p.dinFeeRouter));
        p.dinFeeRouter.addFeeSource(address(p.dinCoordinator));

        // Step 7: DinValidatorStake
        p.dinValidatorStake = DinValidatorStake(Upgrades.deployTransparentProxy(
            "DinValidatorStake.sol:DinValidatorStake", address(this),
            abi.encodeCall(DinValidatorStake.initialize, (address(p.dinToken), address(p.dinCoordinator)))
        ));

        // Step 8: wire DinCoordinator → DinValidatorStake
        p.dinCoordinator.updateValidatorStakeContract(address(p.dinValidatorStake));

        // Step 9: wire DinValidatorStake → DinTreasury for slash distribution
        p.dinValidatorStake.setSlashTreasury(address(p.dinTreasury));

        // Step 10: DINModelRegistry
        p.dinModelRegistry = DINModelRegistry(Upgrades.deployTransparentProxy(
            "DINModelRegistry.sol:DINModelRegistry", address(this),
            abi.encodeCall(DINModelRegistry.initialize, (address(p.dinValidatorStake)))
        ));

        // Step 11: wire DINModelRegistry → DinFeeRouter
        p.dinModelRegistry.setFeeRouter(address(p.dinFeeRouter));

        // Step 12: authorise DINModelRegistry as a fee source on DinFeeRouter
        //          (used by sweepFeesToRouter(), not per-request routing)
        p.dinFeeRouter.addFeeSource(address(p.dinModelRegistry));
    }

    function _mintDin(
        DinCoordinator coordinator,
        address user_,
        uint256 ethAmount
    ) internal {
        vm.deal(user_, ethAmount);
        vm.prank(user_);
        coordinator.depositAndMint{value: ethAmount}();
    }
}

// ─── §3.2 Proxy wiring ────────────────────────────────────────────────────────

contract ProxyWiringTest is PlatformTest {
    Platform p;

    function setUp() public {
        p = _deployPlatform();
    }

    function test_dinToken_coordinatorWired() public view {
        assertEq(p.dinToken.coordinator(), address(p.dinCoordinator));
    }

    function test_dinCoordinator_tokenWired() public view {
        assertEq(address(p.dinCoordinator.dinToken()), address(p.dinToken));
    }

    function test_dinCoordinator_stakeContractWired() public view {
        assertEq(
            address(p.dinCoordinator.dinValidatorStakeContract()),
            address(p.dinValidatorStake)
        );
    }

    function test_dinValidatorStake_tokenWired() public view {
        assertEq(address(p.dinValidatorStake.DIN_TOKEN()), address(p.dinToken));
    }

    function test_dinValidatorStake_coordinatorWired() public view {
        assertEq(
            p.dinValidatorStake.DIN_COORDINATOR(),
            address(p.dinCoordinator)
        );
    }

    function test_dinValidatorStake_slashTreasuryWired() public view {
        assertEq(p.dinValidatorStake.slashTreasury(), address(p.dinTreasury));
    }

    function test_allProxyAdminsOwnedByDeployer() public view {
        // OZ v5 TransparentUpgradeableProxy deploys one ProxyAdmin per proxy,
        // so admin addresses differ. The invariant is that each admin's owner
        // is the deployer (address(this) in the test context).
        assertEq(
            IOwnable(Upgrades.getAdminAddress(address(p.dinToken))).owner(),
            address(this)
        );
        assertEq(
            IOwnable(Upgrades.getAdminAddress(address(p.dinCoordinator)))
                .owner(),
            address(this)
        );
        assertEq(
            IOwnable(Upgrades.getAdminAddress(address(p.dinValidatorStake)))
                .owner(),
            address(this)
        );
        assertEq(
            IOwnable(Upgrades.getAdminAddress(address(p.dinModelRegistry)))
                .owner(),
            address(this)
        );
    }

    function test_dinCoordinator_feeRouterWired() public view {
        assertEq(address(p.dinCoordinator.feeRouter()), address(p.dinFeeRouter));
    }

    function test_dinFeeRouter_coordinatorIsFeeSource() public view {
        assertTrue(p.dinFeeRouter.feeSources(address(p.dinCoordinator)));
    }

    function test_dinFeeRouter_dinTokenWired() public view {
        assertEq(address(p.dinFeeRouter.dinToken()), address(p.dinToken));
    }

    function test_dinFeeRouter_treasuryWired() public view {
        assertEq(p.dinFeeRouter.treasury(), address(p.dinTreasury));
    }

    function test_dinModelRegistry_feeRouterWired() public view {
        assertEq(address(p.dinModelRegistry.feeRouter()), address(p.dinFeeRouter));
    }

    function test_dinFeeRouter_modelRegistryIsFeeSource() public view {
        assertTrue(p.dinFeeRouter.feeSources(address(p.dinModelRegistry)));
    }

    function test_depositAndMint_mintsDinViaProxy() public {
        uint256 eth = 0.01 ether;
        _mintDin(p.dinCoordinator, p.user, eth);
        assertGt(p.dinToken.balanceOf(p.user), 0);
    }
}

// ─── §3.4 Re-initializer protection ──────────────────────────────────────────

contract ReInitializerProtectionTest is PlatformTest {
    Platform p;

    function setUp() public {
        p = _deployPlatform();
    }

    // Proxy cannot be initialized a second time
    function test_proxy_rejectsDoubleInitialize_DinToken() public {
        vm.expectRevert();
        p.dinToken.initialize();
    }

    function test_proxy_rejectsDoubleInitialize_DinCoordinator() public {
        vm.expectRevert();
        p.dinCoordinator.initialize(address(p.dinToken));
    }

    function test_proxy_rejectsDoubleInitialize_DinValidatorStake() public {
        vm.expectRevert();
        p.dinValidatorStake.initialize(
            address(p.dinToken),
            address(p.dinCoordinator)
        );
    }

    function test_proxy_rejectsDoubleInitialize_DINModelRegistry() public {
        vm.expectRevert();
        p.dinModelRegistry.initialize(address(p.dinValidatorStake));
    }

    function test_proxy_rejectsDoubleInitialize_DinTreasury() public {
        vm.expectRevert();
        p.dinTreasury.initialize();
    }

    function test_proxy_rejectsDoubleInitialize_DinFeeRouter() public {
        vm.expectRevert();
        p.dinFeeRouter.initialize(address(p.dinToken), address(p.dinTreasury));
    }

    // Implementation contract cannot be initialized directly (_disableInitializers)
    function test_impl_rejectsDirectInitialize_DinToken() public {
        DinToken impl = new DinToken();
        vm.expectRevert();
        impl.initialize();
    }

    function test_impl_rejectsDirectInitialize_DinCoordinator() public {
        DinCoordinator impl = new DinCoordinator();
        vm.expectRevert();
        impl.initialize(address(1));
    }

    function test_impl_rejectsDirectInitialize_DinValidatorStake() public {
        DinValidatorStake impl = new DinValidatorStake();
        vm.expectRevert();
        impl.initialize(address(1), address(2));
    }

    function test_impl_rejectsDirectInitialize_DINModelRegistry() public {
        DINModelRegistry impl = new DINModelRegistry();
        vm.expectRevert();
        impl.initialize(address(1));
    }

    function test_impl_rejectsDirectInitialize_DinTreasury() public {
        DinTreasury impl = new DinTreasury();
        vm.expectRevert();
        impl.initialize();
    }

    function test_impl_rejectsDirectInitialize_DinFeeRouter() public {
        DinFeeRouter impl = new DinFeeRouter();
        vm.expectRevert();
        impl.initialize(address(1), address(2));
    }
}

// ─── §3.4 DinToken upgrade ────────────────────────────────────────────────────

contract DinTokenUpgradeTest is PlatformTest {
    Platform p;

    function setUp() public {
        p = _deployPlatform();
    }

    function test_preservesBalancesAndWiringAcrossUpgrade() public {
        _mintDin(p.dinCoordinator, p.user, 0.01 ether);
        uint256 balBefore = p.dinToken.balanceOf(p.user);

        Options memory opts;
        opts.referenceContract = "DinToken.sol:DinToken";
        Upgrades.upgradeProxy(
            address(p.dinToken),
            "DinTokenV2.sol:DinTokenV2",
            "",
            opts
        );
        DinTokenV2 upgraded = DinTokenV2(address(p.dinToken));

        assertEq(upgraded.coordinator(), address(p.dinCoordinator));
        assertEq(upgraded.balanceOf(p.user), balBefore);
        assertEq(upgraded.version(), 2);

        // Minting still works via the coordinator after upgrade
        _mintDin(p.dinCoordinator, p.user, 0.001 ether);
        assertGt(upgraded.balanceOf(p.user), balBefore);
    }

    function test_keepsMintRestrictedToCoordinatorAfterUpgrade() public {
        Options memory opts;
        opts.referenceContract = "DinToken.sol:DinToken";
        Upgrades.upgradeProxy(
            address(p.dinToken),
            "DinTokenV2.sol:DinTokenV2",
            "",
            opts
        );

        vm.expectRevert(DinToken.Unauthorized.selector);
        vm.prank(p.user);
        p.dinToken.mint(p.user, 1);
    }

    function test_keepsCoordinatorSetupRestrictedToOwnerAfterUpgrade() public {
        Options memory opts;
        opts.referenceContract = "DinToken.sol:DinToken";
        Upgrades.upgradeProxy(
            address(p.dinToken),
            "DinTokenV2.sol:DinTokenV2",
            "",
            opts
        );

        vm.expectRevert();
        vm.prank(p.other);
        p.dinToken.setCoordinator(address(p.dinCoordinator));
    }
}

// ─── §3.4 DinCoordinator upgrade ─────────────────────────────────────────────

contract DinCoordinatorUpgradeTest is PlatformTest {
    Platform p;

    function setUp() public {
        p = _deployPlatform();
    }

    function test_preservesExchangeRateAndTokenWiringAcrossUpgrade() public {
        uint256 newRate = 2_000_000 * 1e18;
        p.dinCoordinator.updateDinPerEth(newRate);
        _mintDin(p.dinCoordinator, p.user, 0.01 ether);
        uint256 balBefore = p.dinToken.balanceOf(p.user);

        Options memory opts;
        opts.referenceContract = "DinCoordinator.sol:DinCoordinator";
        Upgrades.upgradeProxy(
            address(p.dinCoordinator),
            "DinCoordinatorV2.sol:DinCoordinatorV2",
            "",
            opts
        );
        DinCoordinatorV2 upgraded = DinCoordinatorV2(
            payable(address(p.dinCoordinator))
        );

        assertEq(address(upgraded.dinToken()), address(p.dinToken));
        assertEq(upgraded.dinPerEth(), newRate);
        assertEq(upgraded.version(), 2);
        assertEq(p.dinToken.balanceOf(p.user), balBefore);
    }

    function test_keepsOwnerOnlyFunctionsRestrictedAfterUpgrade() public {
        Options memory opts;
        opts.referenceContract = "DinCoordinator.sol:DinCoordinator";
        Upgrades.upgradeProxy(
            address(p.dinCoordinator),
            "DinCoordinatorV2.sol:DinCoordinatorV2",
            "",
            opts
        );

        vm.expectRevert();
        vm.prank(p.other);
        p.dinCoordinator.updateDinPerEth(1);
    }

    function test_keepsSlasherManagementWiredToStakeContractAfterUpgrade()
        public
    {
        address slasher = address(0xDEAD);
        p.dinCoordinator.addSlasherContract(slasher);
        assertTrue(p.dinValidatorStake.isSlasherContract(slasher));

        Options memory opts;
        opts.referenceContract = "DinCoordinator.sol:DinCoordinator";
        Upgrades.upgradeProxy(
            address(p.dinCoordinator),
            "DinCoordinatorV2.sol:DinCoordinatorV2",
            "",
            opts
        );

        assertTrue(p.dinValidatorStake.isSlasherContract(slasher));
    }
}

// ─── §3.4 DinValidatorStake upgrade ──────────────────────────────────────────

contract DinValidatorStakeUpgradeTest is PlatformTest {
    uint256 constant MIN_STAKE = 10 * 1e18;
    uint256 constant STAKE_DEPOSIT_ETH = 0.01 ether;

    Platform p;

    function setUp() public {
        p = _deployPlatform();

        _mintDin(p.dinCoordinator, p.user, STAKE_DEPOSIT_ETH);
        vm.prank(p.user);
        p.dinToken.approve(address(p.dinValidatorStake), type(uint256).max);
    }

    function test_preservesStakeBalancesAcrossUpgrade() public {
        vm.prank(p.user);
        p.dinValidatorStake.stake(MIN_STAKE);
        uint256 stakeBefore = p.dinValidatorStake.getStake(p.user);

        Options memory opts;
        opts.referenceContract = "DinValidatorStake.sol:DinValidatorStake";
        Upgrades.upgradeProxy(
            address(p.dinValidatorStake),
            "DinValidatorStakeV2.sol:DinValidatorStakeV2",
            "",
            opts
        );
        DinValidatorStakeV2 upgraded = DinValidatorStakeV2(
            address(p.dinValidatorStake)
        );

        assertEq(upgraded.getStake(p.user), stakeBefore);
        assertTrue(upgraded.isValidatorActive(p.user));
        assertEq(upgraded.version(), 2);
    }

    function test_keepsSlasherRegistrationRestrictedToCoordinatorAfterUpgrade()
        public
    {
        Options memory opts;
        opts.referenceContract = "DinValidatorStake.sol:DinValidatorStake";
        Upgrades.upgradeProxy(
            address(p.dinValidatorStake),
            "DinValidatorStakeV2.sol:DinValidatorStakeV2",
            "",
            opts
        );

        vm.expectRevert(DinValidatorStake.NotDINCoordinator.selector);
        vm.prank(p.other);
        p.dinValidatorStake.addSlasherContract(address(0xABCD));
    }

    function test_keepsBlacklistControlWithOwnerAfterUpgrade() public {
        vm.prank(p.user);
        p.dinValidatorStake.stake(MIN_STAKE);

        Options memory opts;
        opts.referenceContract = "DinValidatorStake.sol:DinValidatorStake";
        Upgrades.upgradeProxy(
            address(p.dinValidatorStake),
            "DinValidatorStakeV2.sol:DinValidatorStakeV2",
            "",
            opts
        );

        p.dinValidatorStake.blacklistValidator(p.user);
        assertFalse(p.dinValidatorStake.isValidatorActive(p.user));

        vm.expectRevert();
        vm.prank(p.other);
        p.dinValidatorStake.unblacklistValidator(p.user);
    }
}

// ─── §3.4 DINModelRegistry upgrade ───────────────────────────────────────────

contract DINModelRegistryUpgradeTest is PlatformTest {
    Platform p;

    // Minimal slasher stubs — coordinator and auditor must be registered slashers
    address taskCoordinator;
    address taskAuditor;

    function setUp() public {
        p = _deployPlatform();

        // Deploy mock task contracts owned by p.user — requestModelRegistration
        // calls IOwnable(taskCoordinator).owner() and requires it equals msg.sender.
        taskCoordinator = address(new MockTaskContract(p.user));
        taskAuditor = address(new MockTaskContract(p.user));
        p.dinCoordinator.addSlasherContract(taskCoordinator);
        p.dinCoordinator.addSlasherContract(taskAuditor);
    }

    function test_preservesFeeSettingsAndModelStateAcrossUpgrade() public {
        uint256 newFee = 42;
        p.dinModelRegistry.setProprietaryFee(newFee);

        uint256 fee = p.dinModelRegistry.proprietaryFee();
        bytes32 manifestCID = keccak256("manifest-v1");
        vm.deal(p.user, fee);
        vm.prank(p.user);
        p.dinModelRegistry.requestModelRegistration{value: fee}(
            manifestCID,
            taskCoordinator,
            taskAuditor,
            false
        );
        p.dinModelRegistry.approveModel(0);

        Options memory opts;
        opts.referenceContract = "DINModelRegistry.sol:DINModelRegistry";
        Upgrades.upgradeProxy(
            address(p.dinModelRegistry),
            "DINModelRegistryV2.sol:DINModelRegistryV2",
            "",
            opts
        );
        DINModelRegistryV2 upgraded = DINModelRegistryV2(
            address(p.dinModelRegistry)
        );

        assertEq(upgraded.proprietaryFee(), newFee);
        assertEq(upgraded.totalModels(), 1);
        assertEq(upgraded.version(), 2);

        (address owner, , , , , ) = upgraded.getModel(0);
        assertEq(owner, p.user);
    }

    function test_keepsOwnerOnlyGovernanceRestrictedAfterUpgrade() public {
        Options memory opts;
        opts.referenceContract = "DINModelRegistry.sol:DINModelRegistry";
        Upgrades.upgradeProxy(
            address(p.dinModelRegistry),
            "DINModelRegistryV2.sol:DINModelRegistryV2",
            "",
            opts
        );

        vm.expectRevert();
        vm.prank(p.other);
        p.dinModelRegistry.setProprietaryFee(1);
    }

    function test_keepsPendingRequestsReadableAfterUpgrade() public {
        uint256 fee = p.dinModelRegistry.openSourceFee();
        vm.deal(p.user, fee);
        vm.prank(p.user);
        p.dinModelRegistry.requestModelRegistration{value: fee}(
            keccak256("manifest-pending"),
            taskCoordinator,
            taskAuditor,
            true
        );

        Options memory opts;
        opts.referenceContract = "DINModelRegistry.sol:DINModelRegistry";
        Upgrades.upgradeProxy(
            address(p.dinModelRegistry),
            "DINModelRegistryV2.sol:DINModelRegistryV2",
            "",
            opts
        );

        assertEq(p.dinModelRegistry.totalModelRequests(), 1);

        (address requester, , , , , , bool processed, , ) = p
            .dinModelRegistry
            .modelRequests(0);
        assertEq(requester, p.user);
        assertFalse(processed);

        p.dinModelRegistry.approveModel(0);
        assertEq(p.dinModelRegistry.totalModels(), 1);
    }
}

// ─── §3a DeployPlatform tokenomics overrides (issue #155) ────────────────────

contract DeployPlatformTokenomicsOverrideTest is PlatformTest {
    Platform p;

    function setUp() public {
        p = _deployPlatform();
    }

    function test_dinCoordinator_defaultDinPerEth() public view {
        assertEq(p.dinCoordinator.dinPerEth(), 1_000_000 * 1e18, "default dinPerEth");
    }

    function test_dinCoordinator_defaultMintCap_isUncapped() public view {
        assertEq(p.dinCoordinator.mintCap(), 0, "default mintCap is uncapped");
    }

    function test_dinValidatorStake_defaultMinStake() public view {
        assertEq(p.dinValidatorStake.MIN_STAKE(), 10 * 1e18, "default MIN_STAKE");
    }

    function test_dinValidatorStake_defaultS5Params() public view {
        assertEq(p.dinValidatorStake.s5RecidivismWindow(), 5, "default s5Window");
        assertEq(p.dinValidatorStake.s5RecidivismThreshold(), 3, "default s5Threshold");
        assertEq(p.dinValidatorStake.s5JailDuration(), 7 days, "default s5JailDuration");
    }

    function test_dinValidatorStake_defaultS5GlobalParams() public view {
        assertEq(p.dinValidatorStake.s5GlobalWindow(), 7 days, "default s5GlobalWindow");
        assertEq(p.dinValidatorStake.s5GlobalThreshold(), 6, "default s5GlobalThreshold");
    }

    function test_dinValidatorStake_defaultS6Threshold() public view {
        assertEq(p.dinValidatorStake.s6NoParticipationThreshold(), 3, "default s6Threshold");
    }

    function test_dinCoordinator_overrideDinPerEth_appliesAfterDeploy() public {
        uint256 newRate = 2_000_000 * 1e18;
        p.dinCoordinator.updateDinPerEth(newRate);
        assertEq(p.dinCoordinator.dinPerEth(), newRate, "updated dinPerEth");
    }

    function test_dinCoordinator_overrideMintCap_appliesAfterDeploy() public {
        uint256 cap = 1_000_000 * 1e18;
        p.dinCoordinator.setMintCap(cap);
        assertEq(p.dinCoordinator.mintCap(), cap, "updated mintCap");
    }

    function test_dinValidatorStake_overrideMinStake_appliesAfterDeploy() public {
        uint256 newStake = 50 * 1e18;
        p.dinValidatorStake.setMinStake(newStake);
        assertEq(p.dinValidatorStake.MIN_STAKE(), newStake, "updated minStake");
    }

    function test_dinValidatorStake_overrideS5Params_appliesAfterDeploy() public {
        p.dinValidatorStake.setS5RecidivismParams(10, 5, 14 days);
        assertEq(p.dinValidatorStake.s5RecidivismWindow(), 10, "updated s5Window");
        assertEq(p.dinValidatorStake.s5RecidivismThreshold(), 5, "updated s5Threshold");
        assertEq(p.dinValidatorStake.s5JailDuration(), 14 days, "updated s5JailDuration");
    }

    function test_dinValidatorStake_overrideS5GlobalParams_appliesAfterDeploy() public {
        p.dinValidatorStake.setS5GlobalParams(3 days, 9);
        assertEq(p.dinValidatorStake.s5GlobalWindow(), 3 days, "updated s5GlobalWindow");
        assertEq(p.dinValidatorStake.s5GlobalThreshold(), 9, "updated s5GlobalThreshold");
    }

    function test_dinValidatorStake_overrideS6Threshold_appliesAfterDeploy() public {
        p.dinValidatorStake.setS6NoParticipationThreshold(5);
        assertEq(p.dinValidatorStake.s6NoParticipationThreshold(), 5, "updated s6Threshold");
    }
}

// ─── §3b S1/S2 zero-bps regression tests (issue #155) ────────────────────────
// The setter guards are plain (non-upgradeable) task-contract logic, so the
// task contracts are deployed directly, without the platform or proxies.

contract SlashFractionZeroBpsTest is Test {
    DINTaskCoordinator tc;
    DINTaskAuditor ta;

    function setUp() public {
        // Deploy a stub stake contract address — the setter guards don't call it.
        tc = new DINTaskCoordinator(address(0x1), 1);
        ta = new DINTaskAuditor(address(0x1), address(tc), 1, address(new EnabledModelRegistry()));
    }

    function test_setS1SlashFractionBps_rejectsZero() public {
        vm.expectRevert(TA_InvalidSlashFraction.selector);
        ta.setS1SlashFractionBps(0);
    }

    function test_setS2SlashFractionBps_rejectsZero() public {
        vm.expectRevert(TC_InvalidSlashFraction.selector);
        tc.setS2SlashFractionBps(0);
    }

    function test_setS1SlashFractionBps_rejectsAbove10000() public {
        vm.expectRevert(TA_InvalidSlashFraction.selector);
        ta.setS1SlashFractionBps(10_001);
    }

    function test_setS2SlashFractionBps_rejectsAbove10000() public {
        vm.expectRevert(TC_InvalidSlashFraction.selector);
        tc.setS2SlashFractionBps(10_001);
    }

    function test_setS1SlashFractionBps_accepts1() public {
        ta.setS1SlashFractionBps(1);
        assertEq(ta.s1SlashFractionBps(), 1, "minimum 1 bps accepted");
    }

    function test_setS2SlashFractionBps_accepts10000() public {
        tc.setS2SlashFractionBps(10_000);
        assertEq(tc.s2SlashFractionBps(), 10_000, "10000 bps accepted");
    }

    function test_setS1SlashFractionBps_defaultIsNonZero() public view {
        assertGt(ta.s1SlashFractionBps(), 0, "s1SlashFractionBps always > 0 after deploy");
    }

    function test_setS2SlashFractionBps_defaultIsNonZero() public view {
        assertGt(tc.s2SlashFractionBps(), 0, "s2SlashFractionBps always > 0 after deploy");
    }
}

// ─── §3b S1/S2 zero-amount rounding path (issue #155) ────────────────────────
// With MIN_STAKE < 10_000 wei, MIN_STAKE * bps / 10_000 rounds to 0 even with a
// non-zero fraction. slashPartial reverts InvalidSlashAmount on 0, so before
// the fix slashAuditors / slashAggregators reverted and the GI could not
// advance. Reuses the PR146 GI harness (batch-1 auditors miss their votes,
// agg3 misses its T1 submission); inheriting it also re-runs its 3 tests here.

contract SlashZeroAmountRoundingTest is PR146SlashingRegressionTest {
    function test_roundingPath_S1S2_zeroAmount_doesNotBrick() public {
        address[] memory auditors = _runToSlashAuditors(6);

        vm.prank(admin);
        stake.setMinStake(1);
        // Precondition: both computed slash amounts round to 0.
        assertEq((stake.MIN_STAKE() * ta.s1SlashFractionBps()) / 10_000, 0, "s1Amount rounds to 0");
        assertEq((stake.MIN_STAKE() * tc.s2SlashFractionBps()) / 10_000, 0, "s2Amount rounds to 0");

        uint256 audBefore = stake.getStake(auditors[3]);
        uint256 aggBefore = stake.getStake(agg3);

        vm.startPrank(modelOwner);
        tc.slashAuditors(1);    // batch-1 auditors missed votes (S1)
        tc.slashAggregators(1); // agg3 missed its T1 submission (S2)
        vm.stopPrank();

        assertEq(stake.getStake(auditors[3]), audBefore, "zero S1 amount moves no stake");
        assertEq(stake.getStake(agg3), aggBefore, "zero S2 amount moves no stake");
    }
}
