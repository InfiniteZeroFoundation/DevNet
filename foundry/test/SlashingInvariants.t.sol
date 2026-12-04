// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

// ─────────────────────────────────────────────────────────────────────────────
// Invariant and fuzz coverage for DinValidatorStake.slash() as it exists
// today (task_210726_6 Part 4b, issue #38). Confirms the three properties
// specified in Developer/design/MECHANISM_DESIGN.md §4 against real execution
// rather than reading the source once: staked supply never increases from a
// slash, slashed tokens split between burn and slashTreasury per the #60/#65
// resolution rather than reaching a third party, and no validator can be
// pushed into a negative-stake state.
//
// Those three specified properties are carried by four invariant_ functions
// plus nine fuzz/unit tests -- the first property needs two of them, since the
// per-actor bound alone is too loose (see invariant_totalAccountedStakeMatchesLedger).
// Run: forge test --match-contract SlashingInvariantsTest -vv
// ─────────────────────────────────────────────────────────────────────────────

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {TransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";

import {DinToken} from "../src/DinToken.sol";
import {DinCoordinator} from "../src/DinCoordinator.sol";
import {DinValidatorStake} from "../src/DinValidatorStake.sol";

/// @dev Drives stake()/slash()/unstake()/claimUnstaked() against a fixed pool
///      of actors in random order and amounts, tracking ghost totals so the
///      invariant test can check the stake contract's real DIN balance
///      against what accounting says it should hold.
contract SlashingHandler is Test {
    DinToken public token;
    DinCoordinator public coordinator;
    DinValidatorStake public stake;

    address[] public actors;
    uint256 public ghost_totalStaked;
    uint256 public ghost_totalWithdrawn;
    uint256 public ghost_totalSlashed;
    uint256 public ghost_slashCallCount;
    uint256 public ghost_totalMinted;
    uint256 public ghost_totalBurned;
    uint256 public ghost_totalToTreasury;

    constructor(DinToken _token, DinCoordinator _coordinator, DinValidatorStake _stake) {
        token = _token;
        coordinator = _coordinator;
        stake = _stake;

        for (uint256 i = 0; i < 5; i++) {
            actors.push(makeAddr(string(abi.encodePacked("slashActor", i))));
        }
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function _fund(address who, uint256 dinAmount) internal {
        if (dinAmount == 0) return;
        // dinPerEth defaults to 1_000_000 * 1e18 on DinCoordinator.
        uint256 ethNeeded = (dinAmount * 1e18) / (1_000_000 * 1e18) + 1;
        vm.deal(who, ethNeeded);
        uint256 supplyBefore = token.totalSupply();
        vm.prank(who);
        coordinator.depositAndMint{value: ethNeeded}();
        ghost_totalMinted += token.totalSupply() - supplyBefore;
    }

    function stakeAction(uint256 actorSeed, uint256 amount) external {
        address who = _actor(actorSeed);
        amount = bound(amount, stake.MIN_STAKE(), 1_000_000 ether);

        _fund(who, amount);

        vm.startPrank(who);
        token.approve(address(stake), amount);
        stake.stake(amount);
        vm.stopPrank();

        ghost_totalStaked += amount;
    }

    function slashAction(uint256 actorSeed, uint256 amount) external {
        address who = _actor(actorSeed);
        (uint256 activeStake, uint256 pendingWithdrawals, , , ) = stake.validators(who);
        uint256 slashable = activeStake + pendingWithdrawals;
        if (slashable == 0) return;
        amount = bound(amount, 1, slashable * 2); // sometimes over-slash on purpose

        uint256 actual = stake.slash(who, amount, "FUZZ_SLASH");

        ghost_totalSlashed += actual;
        // Recomputed here rather than read back from the contract, so the
        // invariants check the split instead of restating it.
        ghost_totalBurned += actual / 2;
        ghost_totalToTreasury += actual - actual / 2;
        ghost_slashCallCount++;
    }

    function unstakeAction(uint256 actorSeed, uint256 amount) external {
        address who = _actor(actorSeed);
        (uint256 activeStake, uint256 pendingWithdrawals, , , ) = stake.validators(who);
        if (activeStake == 0 || pendingWithdrawals > 0) return; // one pending withdrawal at a time
        amount = bound(amount, 1, activeStake);

        vm.prank(who);
        stake.unstake(amount);
    }

    function claimAction(uint256 actorSeed, uint256 warpSeed) external {
        address who = _actor(actorSeed);
        (, uint256 pendingWithdrawals, uint64 withdrawAvailableAt, , ) = stake.validators(who);
        if (pendingWithdrawals == 0) return;

        // Even seeds move the clock to the withdrawal deadline. With either
        // seed parity, skip the claim while the withdrawal is still locked.
        if (warpSeed % 2 == 0) {
            vm.warp(withdrawAvailableAt);
        }
        if (vm.getBlockTimestamp() < withdrawAvailableAt) return;

        vm.prank(who);
        try stake.claimUnstaked() {
            ghost_totalWithdrawn += pendingWithdrawals;
        } catch {}
    }

    function actorsLength() external view returns (uint256) {
        return actors.length;
    }
}

contract SlashingInvariantsTest is StdInvariant, Test {
    DinToken tokenImpl;
    DinCoordinator coordinatorImpl;
    DinValidatorStake stakeImpl;

    DinToken token;
    DinCoordinator coordinator;
    DinValidatorStake stake;

    address admin = makeAddr("admin");
    address slasher = makeAddr("slasher");
    address validator1 = makeAddr("validator1");
    address slashTreasury = makeAddr("slashTreasury");
    uint256 initialSupply;

    SlashingHandler handler;

    function _deployPlatform() internal {
        vm.startPrank(admin);

        tokenImpl = new DinToken();
        TransparentUpgradeableProxy tokenProxy = new TransparentUpgradeableProxy(
            address(tokenImpl),
            admin,
            abi.encodeCall(DinToken.initialize, ())
        );
        token = DinToken(address(tokenProxy));

        coordinatorImpl = new DinCoordinator();
        TransparentUpgradeableProxy coordinatorProxy = new TransparentUpgradeableProxy(
            address(coordinatorImpl),
            admin,
            abi.encodeCall(DinCoordinator.initialize, (address(token)))
        );
        coordinator = DinCoordinator(address(coordinatorProxy));

        token.setCoordinator(address(coordinator));

        stakeImpl = new DinValidatorStake();
        TransparentUpgradeableProxy stakeProxy = new TransparentUpgradeableProxy(
            address(stakeImpl),
            admin,
            abi.encodeCall(
                DinValidatorStake.initialize,
                (address(token), address(coordinator))
            )
        );
        stake = DinValidatorStake(address(stakeProxy));

        coordinator.updateValidatorStakeContract(address(stake));

        vm.stopPrank();
    }

    function _fund(address who, uint256 dinAmount) internal {
        uint256 ethNeeded = (dinAmount * 1e18) / (1_000_000 * 1e18) + 1;
        vm.deal(who, ethNeeded);
        vm.prank(who);
        coordinator.depositAndMint{value: ethNeeded}();
    }

    // ─────────────────────────────────────────────────────────────────────
    // Invariant test: random sequences of stake/slash/unstake/claim
    // ─────────────────────────────────────────────────────────────────────

    function setUp() public {
        _deployPlatform();

        handler = new SlashingHandler(token, coordinator, stake);

        vm.prank(admin);
        coordinator.addSlasherContract(address(handler));

        vm.prank(admin);
        stake.setSlashTreasury(slashTreasury);

        // Captured rather than assumed zero: DinToken.initialize() mints
        // nothing today, but the supply identity below should not silently
        // depend on that staying true.
        initialSupply = token.totalSupply();

        targetContract(address(handler));
    }

    /// @dev The stake contract's real DIN balance must always equal
    ///      (total staked - total withdrawn - total slashed): slash() moves
    ///      the slashed amount out via burn and/or transfer to slashTreasury,
    ///      so what remains in the contract's balance is only what is still
    ///      accounted for, plus nothing beyond what claimUnstaked() has paid
    ///      out.
    function invariant_contractBalanceMatchesStakedMinusWithdrawn() public view {
        uint256 expected = handler.ghost_totalStaked()
            - handler.ghost_totalWithdrawn()
            - handler.ghost_totalSlashed();
        assertEq(token.balanceOf(address(stake)), expected);
    }

    /// @dev The contract's internal accounting must equal the same ledger its
    ///      token balance does. Paired with the balance invariant above this is
    ///      solvency: every unit of stake the contract believes it owes is a
    ///      unit it actually holds. This is what carries MECHANISM_DESIGN.md
    ///      §4's "total staked supply never increases after a slash" -- an
    ///      exact equality, not the loose per-actor bound below, which a slash
    ///      that wrongly *raised* an actor's stake could still satisfy.
    function invariant_totalAccountedStakeMatchesLedger() public view {
        uint256 total;
        for (uint256 i = 0; i < handler.actorsLength(); i++) {
            (uint256 activeStake, uint256 pendingWithdrawals, , , ) = stake.validators(handler.actors(i));
            total += activeStake + pendingWithdrawals;
        }
        assertEq(
            total,
            handler.ghost_totalStaked() - handler.ghost_totalWithdrawn() - handler.ghost_totalSlashed()
        );
    }

    /// @dev Slashed tokens leave the stake contract in the 50/50 split resolved
    ///      in MECHANISM_DESIGN.md §4: half burned, half to slashTreasury (an
    ///      odd wei goes to the treasury). Nothing reaches a third party -- that
    ///      follows jointly from these two assertions and the balance invariant
    ///      above, which together account for every unit that left.
    ///      The unset-treasury fallback (both halves burned) is covered by
    ///      DinValidatorStake.t.sol:test_slash_burns100PercentWhenNoTreasurySet.
    function invariant_slashedAmountSplitsBetweenBurnAndTreasury() public view {
        if (handler.ghost_slashCallCount() == 0) return;
        assertEq(token.balanceOf(slashTreasury), handler.ghost_totalToTreasury());
        assertEq(
            token.totalSupply(),
            initialSupply + handler.ghost_totalMinted() - handler.ghost_totalBurned()
        );
    }

    /// @dev No sequence of stake/slash/unstake/claim calls can leave any
    ///      tracked actor with an activeStake+pendingWithdrawals sum that
    ///      exceeds what they ever staked (uint256 underflow would revert
    ///      the whole run before this assertion could even be reached, but
    ///      this additionally proves the accounting never "creates" stake).
    ///      This is a loose per-actor bound, not the exact property --
    ///      invariant_totalAccountedStakeMatchesLedger above carries that.
    function invariant_noActorStakeExceedsWhatWasEverStaked() public view {
        for (uint256 i = 0; i < handler.actorsLength(); i++) {
            address actor = handler.actors(i);
            (uint256 activeStake, uint256 pendingWithdrawals, , , ) = stake.validators(actor);
            assertLe(activeStake + pendingWithdrawals, handler.ghost_totalStaked());
        }
    }

    // ─────────────────────────────────────────────────────────────────────
    // Direct fuzz tests: sharper, single-call assertions the invariant
    // runner's random walk won't reliably hit on its own.
    // ─────────────────────────────────────────────────────────────────────

    function _setUpSingleValidator(uint256 stakeAmount) internal returns (uint256) {
        stakeAmount = bound(stakeAmount, stake.MIN_STAKE(), 1_000_000 ether);
        _fund(validator1, stakeAmount);

        vm.startPrank(validator1);
        token.approve(address(stake), stakeAmount);
        stake.stake(stakeAmount);
        vm.stopPrank();

        vm.prank(admin);
        coordinator.addSlasherContract(slasher);

        return stakeAmount;
    }

    function testFuzz_slash_actualAmountNeverExceedsRequestedOrSlashable(
        uint256 stakeAmount,
        uint256 slashAmount
    ) public {
        stakeAmount = _setUpSingleValidator(stakeAmount);
        slashAmount = bound(slashAmount, 1, stakeAmount * 3);

        vm.prank(slasher);
        uint256 actual = stake.slash(validator1, slashAmount, "TEST");

        assertLe(actual, slashAmount);
        assertLe(actual, stakeAmount);
    }

    function testFuzz_slash_overSlashCapsInsteadOfReverting(
        uint256 stakeAmount,
        uint256 excessBps
    ) public {
        stakeAmount = _setUpSingleValidator(stakeAmount);
        // Request between 1x and 10x the staked amount.
        excessBps = bound(excessBps, 10_000, 100_000);
        uint256 requested = (stakeAmount * excessBps) / 10_000;

        vm.prank(slasher);
        uint256 actual = stake.slash(validator1, requested, "TEST");

        assertEq(actual, stakeAmount);
        assertEq(stake.getStake(validator1), 0);
    }

    function testFuzz_slash_neverLeavesNegativeAccounting(
        uint256 stakeAmount,
        uint256 slashAmount
    ) public {
        stakeAmount = _setUpSingleValidator(stakeAmount);
        slashAmount = bound(slashAmount, 1, stakeAmount);

        vm.prank(slasher);
        stake.slash(validator1, slashAmount, "TEST");

        // uint256 storage can't go negative -- if the arithmetic in slash()
        // were wrong this call would have reverted with an underflow before
        // reaching here. Assert the resulting stake is exactly what's left.
        assertEq(stake.getStake(validator1), stakeAmount - slashAmount);
    }

    function testFuzz_slash_splitsBetweenBurnAndTreasury(
        uint256 stakeAmount,
        uint256 slashAmount
    ) public {
        stakeAmount = _setUpSingleValidator(stakeAmount);
        vm.prank(admin);
        stake.setSlashTreasury(slashTreasury);
        slashAmount = bound(slashAmount, 1, stakeAmount);

        uint256 supplyBefore = token.totalSupply();
        uint256 contractBalanceBefore = token.balanceOf(address(stake));
        uint256 treasuryBefore = token.balanceOf(slashTreasury);

        vm.prank(slasher);
        uint256 actual = stake.slash(validator1, slashAmount, "TEST");

        assertGt(actual, 0);
        // These three together are the no-leak property: exactly `actual` left
        // the contract, and burn + treasury account for all of it.
        assertEq(contractBalanceBefore - token.balanceOf(address(stake)), actual);
        assertEq(supplyBefore - token.totalSupply(), actual / 2);
        assertEq(token.balanceOf(slashTreasury) - treasuryBefore, actual - actual / 2);
    }

    function test_slash_unauthorizedCallerReverts() public {
        _setUpSingleValidator(1_000 ether);

        vm.prank(validator1);
        vm.expectRevert(); // NotSlasherContract
        stake.slash(validator1, 1, "TEST");
    }

    function test_slash_zeroAmountReverts() public {
        _setUpSingleValidator(1_000 ether); // already registers `slasher`

        vm.prank(slasher);
        vm.expectRevert(); // InvalidSlashAmount
        stake.slash(validator1, 0, "TEST");
    }

    function test_slash_zeroAddressReverts() public {
        vm.prank(admin);
        coordinator.addSlasherContract(slasher);

        vm.prank(slasher);
        vm.expectRevert(); // InvalidAddress
        stake.slash(address(0), 1, "TEST");
    }

    function testFuzz_sequentialSlashes_stakeMonotonicallyDecreasing(
        uint256 stakeAmount,
        uint256 firstSlash,
        uint256 secondSlash
    ) public {
        stakeAmount = _setUpSingleValidator(stakeAmount);
        firstSlash = bound(firstSlash, 1, stakeAmount / 2);
        secondSlash = bound(secondSlash, 1, stakeAmount / 2);

        uint256 before = stake.getStake(validator1);

        vm.prank(slasher);
        stake.slash(validator1, firstSlash, "TEST_1");
        uint256 afterFirst = stake.getStake(validator1);
        assertLt(afterFirst, before);

        vm.prank(slasher);
        stake.slash(validator1, secondSlash, "TEST_2");
        uint256 afterSecond = stake.getStake(validator1);
        assertLe(afterSecond, afterFirst);
    }

    /// @dev A slash that eats into pendingWithdrawals (because activeStake
    ///      alone is insufficient) must also clear withdrawAvailableAt once
    ///      pendingWithdrawals hits zero, otherwise claimUnstaked() would be
    ///      claimable-in-principle for a balance of zero.
    function test_slash_clearsWithdrawTimestampWhenPendingFullyConsumed() public {
        uint256 stakeAmount = _setUpSingleValidator(1_000 ether);

        vm.prank(validator1);
        stake.unstake(stakeAmount); // moves everything into pendingWithdrawals

        vm.prank(slasher);
        stake.slash(validator1, stakeAmount, "TEST");

        (, uint256 pendingWithdrawals, uint64 withdrawAvailableAt, , ) = stake.validators(validator1);
        assertEq(pendingWithdrawals, 0);
        assertEq(withdrawAvailableAt, 0);
    }

    // ─────────────────────────────────────────────────────────────────────
    // S1/S2 partial-slash fraction tests
    // ─────────────────────────────────────────────────────────────────────

    function test_s1_slashFraction_appliedBySlashPartial() public {
        uint256 stakeAmt = _setUpSingleValidator(stake.MIN_STAKE() * 10);
        uint256 fractionBps = 3000; // 30%
        uint256 expectedPartial = (stake.MIN_STAKE() * fractionBps) / 10_000;

        vm.prank(slasher);
        uint256 actual = stake.slashPartial(validator1, expectedPartial, "AUD_NO_VOTE", 1);

        assertEq(actual, expectedPartial, "partial amount should match 30% of minStake");
        (uint256 activeStake, , , , ) = stake.validators(validator1);
        assertEq(activeStake, stakeAmt - expectedPartial, "stake decremented by partial amount");
    }

    function testFuzz_s1_slashPartial_neverExceedsRequestedAmount(
        uint256 fractionBps,
        uint256 stakeMultiplier
    ) public {
        fractionBps = bound(fractionBps, 1, 10_000);
        stakeMultiplier = bound(stakeMultiplier, 1, 100);
        _setUpSingleValidator(stake.MIN_STAKE() * stakeMultiplier);

        uint256 partialAmt = (stake.MIN_STAKE() * fractionBps) / 10_000;
        if (partialAmt == 0) return;

        vm.prank(slasher);
        uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 1);

        assertLe(actual, partialAmt, "partial slash never exceeds requested amount");
        assertLe(actual, stake.MIN_STAKE(), "partial slash never exceeds minStake");
    }

    function test_s2_badConsensus_usesFullSlash() public {
        // BAD_CONSENSUS is handled by slash(), not slashPartial() — verify full minStake.
        uint256 stakeAmt = _setUpSingleValidator(stake.MIN_STAKE() * 10);
        uint256 fullAmount = stake.MIN_STAKE();

        vm.prank(slasher);
        uint256 actual = stake.slash(validator1, fullAmount, "AGG_T1_BAD_CONSENSUS");

        assertEq(actual, fullAmount, "bad-consensus slash uses full minStake");
        (uint256 activeStake, , , , ) = stake.validators(validator1);
        assertEq(activeStake, stakeAmt - fullAmount);
    }

    // ─────────────────────────────────────────────────────────────────────
    // S5 recidivism escalation tests
    // ─────────────────────────────────────────────────────────────────────

    function test_s5_recidivism_escalatesToFullSlashOnThreshold() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);

        // Default: window=5, threshold=3, jailDuration=7days.
        uint256 threshold = stake.s5RecidivismThreshold();
        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000; // 30%

        // First (threshold-1) calls: partial slashes, no escalation.
        for (uint256 i = 1; i < threshold; i++) {
            vm.prank(slasher);
            uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", i);
            assertEq(actual, partialAmt, "below threshold: partial amount applied");
        }

        // threshold-th call: escalation fires — full MIN_STAKE slash.
        vm.prank(slasher);
        uint256 escalated = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", threshold);
        assertEq(escalated, stake.MIN_STAKE(), "at threshold: full MIN_STAKE slashed");

        // Validator should now be jailed.
        (, , , uint64 jailedUntil, ) = stake.validators(validator1);
        assertGt(jailedUntil, block.timestamp, "validator jailed after S5 escalation");

        // Ring should be cleared after escalation. Ring is namespaced per calling
        // slasher contract (see DinValidatorStake._partialSlashGIs), so pass `slasher`
        // — the address that pranked the slashPartial calls above.
        uint256[] memory ring = stake.getPartialSlashGIs(validator1, slasher);
        assertEq(ring.length, 0, "ring cleared after escalation");
    }

    function test_s5_recidivism_windowExpiry_resetsCount() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);

        // Default window = 5 GIs. Partial slashes at GI 1, 2, 3 (threshold would be hit at 3).
        // But if next slash is at GI 6 (>= GI 1 + window 5), GI 1 expires, count drops to 2.
        vm.prank(admin);
        stake.setS5RecidivismParams(5, 3, 7 days); // explicit: window=5, threshold=3

        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000;

        vm.prank(slasher); stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 1); // ring: [1]
        vm.prank(slasher); stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 2); // ring: [1,2]
        // GI 6: GI 1 falls outside window (6 - 1 = 5 >= window 5), trimmed. ring becomes [2, 6] → count=2 < threshold=3.
        vm.prank(slasher);
        uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 6);
        assertEq(actual, partialAmt, "window expiry: count resets, partial amount applied");

        // Ring is namespaced per calling slasher contract — see note above.
        uint256[] memory ring = stake.getPartialSlashGIs(validator1, slasher);
        assertEq(ring.length, 2, "ring has 2 entries after trim: [2, 6]");
    }

    function test_s5_params_setterValidates() public {
        vm.startPrank(admin);
        // window=0 should revert
        vm.expectRevert(DinValidatorStake.InvalidS5Params.selector);
        stake.setS5RecidivismParams(0, 3, 7 days);
        // threshold > window should revert
        vm.expectRevert(DinValidatorStake.InvalidS5Params.selector);
        stake.setS5RecidivismParams(3, 5, 7 days);
        // jailDuration above MAX_S5_JAIL_DURATION should revert (issue No. 321:
        // bounds the value so it can't truncate the uint64 cast or overflow
        // _jailInternal's block.timestamp + duration on escalation). Read the
        // bound before expectRevert — stake.MAX_S5_JAIL_DURATION() is itself
        // an external call and would otherwise consume the "next call" slot.
        uint256 maxJailDuration = stake.MAX_S5_JAIL_DURATION();
        vm.expectRevert(DinValidatorStake.InvalidS5Params.selector);
        stake.setS5RecidivismParams(10, 5, maxJailDuration + 1);
        // valid should succeed
        stake.setS5RecidivismParams(10, 5, 14 days);
        assertEq(stake.s5RecidivismWindow(), 10);
        assertEq(stake.s5RecidivismThreshold(), 5);
        assertEq(stake.s5JailDuration(), 14 days);
        vm.stopPrank();
    }

    function test_s5_recidivism_escalation_atMaxJailDuration_doesNotOverflow() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);

        uint256 maxDuration = stake.MAX_S5_JAIL_DURATION();
        vm.prank(admin);
        stake.setS5RecidivismParams(5, 3, maxDuration);

        uint256 threshold = stake.s5RecidivismThreshold();
        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000; // 30%

        for (uint256 i = 1; i < threshold; i++) {
            vm.prank(slasher);
            stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", i);
        }

        // threshold-th call escalates and jails for maxDuration. Before the
        // issue No. 321 fix this reverted with a uint64 overflow panic in
        // _jailInternal's block.timestamp + duration.
        vm.prank(slasher);
        uint256 escalated = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", threshold);
        assertEq(escalated, stake.MIN_STAKE(), "at threshold: full MIN_STAKE slashed");

        (, , , uint64 jailedUntil, ) = stake.validators(validator1);
        // casting to 'uint64' is safe because MAX_S5_JAIL_DURATION (365 days)
        // is far below type(uint64).max.
        // forge-lint: disable-next-line(unsafe-typecast)
        assertEq(jailedUntil, uint64(block.timestamp) + uint64(maxDuration), "jailedUntil set without overflow");
    }

    // ─────────────────────────────────────────────────────────────────────
    // S5 global (cross-model) level tests (issue No. 193)
    // ─────────────────────────────────────────────────────────────────────

    /// @dev Registers a second slasher contract, standing in for another
    ///      model's task contract (or the same model's other task contract).
    function _addSecondSlasher() internal returns (address slasher2) {
        slasher2 = makeAddr("slasher2");
        vm.prank(admin);
        coordinator.addSlasherContract(slasher2);
    }

    function test_s5Global_defaults() public view {
        assertEq(stake.s5GlobalWindow(), 7 days, "default s5GlobalWindow");
        assertEq(stake.s5GlobalThreshold(), 6, "default s5GlobalThreshold");
    }

    /// @dev The #193 attack: (threshold - 1) misses on each of several models
    ///      never trips a per-slasher ring, but the global level adds them up.
    function test_s5Global_escalatesAcrossSlashers() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);
        address slasher2 = _addSecondSlasher();
        address slasher3 = makeAddr("slasher3");
        vm.prank(admin);
        coordinator.addSlasherContract(slasher3);

        // Per-slasher: window 5, threshold 3. Global: 7 days, threshold 6.
        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000;
        address[3] memory slashers = [slasher, slasher2, slasher3];

        // Five partial slashes, at most 2 per slasher: no level reached yet.
        uint256 n;
        for (uint256 gi = 1; gi <= 2; gi++) {
            for (uint256 k = 0; k < 3; k++) {
                if (n == 5) break;
                vm.warp(block.timestamp + 1 hours);
                vm.prank(slashers[k]);
                uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", gi);
                assertEq(actual, partialAmt, "below both thresholds: partial amount");
                n++;
            }
        }
        assertEq(stake.getPartialSlashTimes(validator1).length, 5, "global ring holds 5");

        // Sixth, from slasher3 (its 2nd): per-slasher count 2 < 3, global 6 >= 6.
        vm.warp(block.timestamp + 1 hours);
        vm.expectEmit(true, true, false, true, address(stake));
        emit DinValidatorStake.ValidatorEscalatedS5Global(validator1, stake.MIN_STAKE(), 6, slasher3);
        vm.prank(slasher3);
        uint256 escalated = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 2);
        assertEq(escalated, stake.MIN_STAKE(), "global level: full MIN_STAKE slashed");

        (, , , uint64 jailedUntil, ) = stake.validators(validator1);
        assertGt(jailedUntil, block.timestamp, "validator jailed after global S5 escalation");
        assertEq(stake.getPartialSlashTimes(validator1).length, 0, "global ring cleared");
        assertEq(stake.getPartialSlashGIs(validator1, slasher3).length, 0, "caller ring cleared");
    }

    /// @dev The misses that fed a global escalation must not count again in
    ///      the other slashers' per-slasher rings: one new miss after the jail
    ///      is a partial slash, not a second MIN_STAKE escalation.
    function test_s5Global_escalationSettlesOtherSlashersRings() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);
        address slasher2 = _addSecondSlasher();
        address slasher3 = makeAddr("slasher3");
        vm.prank(admin);
        coordinator.addSlasherContract(slasher3);

        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000;
        address[3] memory slashers = [slasher, slasher2, slasher3];

        // Two misses per slasher; the sixth (slasher3, GI 2) escalates globally.
        for (uint256 gi = 1; gi <= 2; gi++) {
            for (uint256 k = 0; k < 3; k++) {
                vm.prank(slashers[k]);
                stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", gi);
            }
        }
        assertEq(stake.s5EscalationEpoch(validator1), 1, "one escalation recorded");
        assertEq(stake.getPartialSlashGIs(validator1, slasher).length, 0, "other slasher's ring settled");
        assertEq(stake.getPartialSlashGIs(validator1, slasher2).length, 0, "other slasher's ring settled");

        // Jail served; one new miss on slasher at GI 3.
        vm.warp(block.timestamp + stake.s5JailDuration() + 1);
        vm.prank(slasher);
        uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 3);
        assertEq(actual, partialAmt, "pre-escalation misses not counted twice");
        assertEq(stake.getPartialSlashGIs(validator1, slasher).length, 1, "ring restarts from the new miss");
        assertEq(stake.s5EscalationEpoch(validator1), 1, "no second escalation");
    }

    /// @dev A per-slasher escalation also clears the global ring, so it settles
    ///      the other slashers' rings too, for the same reason.
    function test_s5_perSlasherEscalation_settlesOtherSlashersRings() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);
        address slasher2 = _addSecondSlasher();

        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000;
        vm.prank(slasher2); stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 1);
        vm.prank(slasher2); stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 2);
        // Third miss on slasher escalates through its own ring (global count 5 < 6).
        for (uint256 gi = 1; gi <= 3; gi++) {
            vm.prank(slasher);
            stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", gi);
        }
        assertEq(stake.s5EscalationEpoch(validator1), 1, "per-slasher escalation recorded");

        vm.warp(block.timestamp + stake.s5JailDuration() + 1);
        vm.prank(slasher2);
        uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 3);
        assertEq(actual, partialAmt, "slasher2's earlier misses settled by the escalation");
        assertEq(stake.getPartialSlashGIs(validator1, slasher2).length, 1, "ring restarts from the new miss");
    }

    /// @dev Same-model split: S1 (auditor contract) and S2 (coordinator) are
    ///      separate slashers, so their misses used to sit in separate rings.
    function test_s5Global_addsUpTwoSlashersOfOneModel() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);
        address coordinatorLike = _addSecondSlasher();
        vm.prank(admin);
        stake.setS5GlobalParams(7 days, 4);

        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000;
        vm.prank(slasher);          stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 1);
        vm.prank(coordinatorLike);  stake.slashPartial(validator1, partialAmt, "AGG_T1_NO_SUBMISSION", 1);
        vm.prank(slasher);          stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 2);

        vm.prank(coordinatorLike);
        uint256 escalated = stake.slashPartial(validator1, partialAmt, "AGG_T1_NO_SUBMISSION", 2);
        assertEq(escalated, stake.MIN_STAKE(), "S1 + S2 misses add up on the global level");
    }

    function test_s5Global_windowExpiry_resetsCount() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);
        address slasher2 = _addSecondSlasher();
        vm.prank(admin);
        stake.setS5GlobalParams(1 days, 3);

        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000;
        vm.prank(slasher);  stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 1);
        vm.prank(slasher2); stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 1);

        // A full window later both entries have expired: count is 1, not 3.
        vm.warp(block.timestamp + 1 days);
        vm.prank(slasher2);
        uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", 2);
        assertEq(actual, partialAmt, "expired entries trimmed: partial amount applied");
        assertEq(stake.getPartialSlashTimes(validator1).length, 1, "only the new entry remains");
    }

    /// @dev 0/0 is the off switch, and what an upgraded proxy reads for the
    ///      new fields until setS5GlobalParams is called.
    function test_s5Global_offWhenZero() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 20);
        address slasher2 = _addSecondSlasher();
        address slasher3 = makeAddr("slasher3");
        vm.prank(admin);
        coordinator.addSlasherContract(slasher3);
        vm.prank(admin);
        stake.setS5GlobalParams(0, 0);

        uint256 partialAmt = (stake.MIN_STAKE() * 3000) / 10_000;
        address[3] memory slashers = [slasher, slasher2, slasher3];
        for (uint256 gi = 1; gi <= 2; gi++) {
            for (uint256 k = 0; k < 3; k++) {
                vm.prank(slashers[k]);
                uint256 actual = stake.slashPartial(validator1, partialAmt, "AUD_NO_VOTE", gi);
                assertEq(actual, partialAmt, "global level off: partial amount only");
            }
        }
        assertEq(stake.getPartialSlashTimes(validator1).length, 0, "global ring untouched when off");
    }

    function test_s5Global_setterValidates() public {
        vm.startPrank(admin);
        vm.expectRevert(DinValidatorStake.InvalidS5Params.selector);
        stake.setS5GlobalParams(0, 6);
        vm.expectRevert(DinValidatorStake.InvalidS5Params.selector);
        stake.setS5GlobalParams(7 days, 0);
        stake.setS5GlobalParams(3 days, 9);
        assertEq(stake.s5GlobalWindow(), 3 days);
        assertEq(stake.s5GlobalThreshold(), 9);
        stake.setS5GlobalParams(0, 0);
        assertEq(stake.s5GlobalThreshold(), 0);
        vm.stopPrank();

        vm.prank(validator1);
        vm.expectRevert(); // OwnableUnauthorizedAccount
        stake.setS5GlobalParams(1 days, 2);
    }

    // ─────────────────────────────────────────────────────────────────────
    // S6 no-participation counter tests
    // ─────────────────────────────────────────────────────────────────────

    function test_s6_belowThreshold_noSlash() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 10);
        uint256 threshold = stake.s6NoParticipationThreshold(); // default 3

        uint256 stakeBefore = stake.getStake(validator1);
        for (uint256 i = 1; i < threshold; i++) {
            vm.prank(slasher);
            uint256 slashed = stake.recordNoParticipation(validator1, "S6_NO_PARTICIPATION");
            assertEq(slashed, 0, "below threshold: no slash fires");
        }
        assertEq(stake.getStake(validator1), stakeBefore, "stake unchanged below threshold");
    }

    function test_s6_atThreshold_escalatingSlashFires() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 10);
        uint256 threshold = stake.s6NoParticipationThreshold(); // 3
        uint256 minStakeAmt = stake.MIN_STAKE();

        // Bring count up to threshold - 1 with no-ops.
        for (uint256 i = 1; i < threshold; i++) {
            vm.prank(slasher);
            stake.recordNoParticipation(validator1, "S6_NO_PARTICIPATION");
        }

        // threshold-th call: 10% * 1 breach = 10% of MIN_STAKE.
        uint256 expected1 = minStakeAmt / 10;
        vm.prank(slasher);
        uint256 slashed1 = stake.recordNoParticipation(validator1, "S6_NO_PARTICIPATION");
        assertEq(slashed1, expected1, "first breach: 10% of MIN_STAKE");

        // (threshold+1)-th call: 10% * 2 breaches = 20% of MIN_STAKE.
        uint256 expected2 = (minStakeAmt * 2) / 10;
        vm.prank(slasher);
        uint256 slashed2 = stake.recordNoParticipation(validator1, "S6_NO_PARTICIPATION");
        assertEq(slashed2, expected2, "second breach: 20% of MIN_STAKE");
    }

    function test_s6_escalation_capsAtMinStake() public {
        _setUpSingleValidator(stake.MIN_STAKE() * 100);
        uint256 threshold = stake.s6NoParticipationThreshold();
        uint256 minStakeAmt = stake.MIN_STAKE();

        // Drive count to threshold + 9 (10th breach = 100% of MIN_STAKE).
        for (uint256 i = 1; i <= threshold + 9; i++) {
            vm.prank(slasher);
            uint256 slashed = stake.recordNoParticipation(validator1, "S6_NO_PARTICIPATION");
            if (i >= threshold) {
                uint256 breach = i - threshold + 1;
                uint256 expected = breach <= 10 ? (minStakeAmt * breach) / 10 : minStakeAmt;
                assertEq(slashed, expected, "escalation amount correct");
            }
        }

        // 11th breach: capped at MIN_STAKE.
        vm.prank(slasher);
        uint256 capped = stake.recordNoParticipation(validator1, "S6_NO_PARTICIPATION");
        assertEq(capped, minStakeAmt, "escalation capped at MIN_STAKE");
    }
}
