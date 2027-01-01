// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DINTaskCoordinator} from "../../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";
import {DinValidatorStake} from "../../src/DinValidatorStake.sol";
import {DinEmission} from "../../src/DinEmission.sol";
import "../../src/DINShared.sol";
import {SystemRound} from "./SystemRound.sol";

/// @title What can happen on the network, in any order.
/// @notice The random test calls these eight functions with random numbers.
///         Each of them also moves a round forward, because without steady
///         progress nothing else on the list has anything to work on.
contract SystemHandler is SystemRound {
    constructor() {
        _setUpPlayers();
    }

    // ── The moves ────────────────────────────────────────────────────────────

    /// @notice One model moves on by one to four small steps.
    function playRound(uint256 seed) external {
        _play(seed);
    }

    function _play(uint256 seed) internal {
        _wake(seed);
        if (live.length == 0) return;
        uint256 m = live[_pick(seed, "model", live.length)];
        if (models[m].silentFor == 0 && _pick(seed, "silent", 40) == 0) {
            models[m].silentFor = 1 + _pick(seed, "howlong", 8);
            _note("owner silent for a while");
        }
        uint256 steps = 1 + _pick(seed, "steps", 4);
        for (uint256 i = 0; i < steps; i++) _step(m, _roll(seed, vm.toString(i)));
    }

    /// @notice Time passes, from a minute to three days.
    function passTime(uint256 seed) external {
        _play(seed);
        uint256 secs = _pick(seed, "long", 3) == 0 ? _pick(seed, "t", 3 days) : _pick(seed, "t", 2 hours);
        vm.warp(vm.getBlockTimestamp() + 60 + secs);
        vm.roll(vm.getBlockNumber() + 1 + secs / 60);
    }

    /// @notice Validators add stake, ask to leave, leave, or come back from jail.
    function moveStake(uint256 seed) external {
        _play(seed);
        for (uint256 i = 0; i < 3; i++) {
            _moveStake(validators[_pick(seed, vm.toString(i), VALIDATORS)], _roll(seed, vm.toString(i)));
        }
        // Someone in jail is the likeliest to look at their stake.
        for (uint256 i = 0; i < VALIDATORS; i++) {
            if (jailedUntil[validators[i]] != 0) return _moveStake(validators[i], _roll(seed, "jailed"));
        }
    }

    /// @notice People collect what they earned, in any order, twice if they can.
    function collect(uint256 seed) external {
        _play(seed);
        uint256 m = _pick(seed, "model", models.length);
        uint256 last = models[m].tc.GI();
        if (last == 0) return;
        uint256 gi = 1 + _pick(seed, "gi", last);
        for (uint256 i = 0; i < 4; i++) _collect(m, gi, _anyone(_roll(seed, vm.toString(i))));
        if (_pick(seed, "places", 2) == 0) _release(m, gi);
    }

    /// @notice Someone challenges a combined result, or a challenge moves on.
    function challengeResult(uint256 seed) external {
        _play(seed);
        if (resultDisputes.length > 0 && _pick(seed, "act", 3) != 0) {
            return _resultDisputeMoves(_pick(seed, "which", resultDisputes.length), seed);
        }
        _openResultDispute(seed);
    }

    /// @notice An auditor challenges the test data, or a challenge moves on.
    function challengeTestData(uint256 seed) external {
        _play(seed);
        if (live.length == 0) return;
        _dataDispute(live[_pick(seed, "model", live.length)], seed);
    }

    /// @notice The representative and the shared contracts do their chores.
    function housekeeping(uint256 seed) external {
        _play(seed);
        uint256 what = _pick(seed, "what", 5);
        if (what == 0 && live.length > 0) {
            uint256 m = live[_pick(seed, "model", live.length)];
            vm.prank(rep);
            registry.disableModel(m);
            models[m].disabled = true;
            _note("model stopped by the representative");
        } else if (what == 1) {
            _sweep();
        } else if (what == 2 && live.length > 0) {
            uint256 m = live[_pick(seed, "model", live.length)];
            uint256 gi = models[m].tc.GI() + 1;
            // Anyone may trigger issuance, but only for a model that is allowed to run.
            if (!models[m].disabled) _issue(m, gi);
        } else if (what == 3 && live.length > 0) {
            uint256 m = live[_pick(seed, "model", live.length)];
            uint256 gi = models[m].tc.GI();
            if (gi > 0 && !rounds[m][gi].ended) _payIn(m, gi, 1 ether);
        } else {
            _checkStakes("R4: someone lost stake outside the rules");
        }
    }

    /// @notice Someone tries a thing that is not theirs to do, or not yet.
    function breakRules(uint256 seed) external {
        _play(seed);
        uint256 m = _pick(seed, "model", models.length);
        _tryForbidden(m, seed);
        _tryForbidden(m, _roll(seed, "again"));
    }

    // ── Stake ────────────────────────────────────────────────────────────────

    function _moveStake(address v, uint256 seed) internal {
        uint256 nowTs = vm.getBlockTimestamp();
        if (jailedUntil[v] != 0) {
            // People with something to come back to wait out their time.
            if (nowTs < jailedUntil[v] && seed % 3 == 0) vm.warp(jailedUntil[v]);
            nowTs = vm.getBlockTimestamp();
            bytes memory back = abi.encodeCall(stake.reactivate, ());
            if (nowTs < jailedUntil[v]) {
                _mustFail(
                    v, address(stake), back, DinValidatorStake.JailPeriodNotExpired.selector, "R2: out of jail early"
                );
                // More stake doesn't open the door.
                if (_roll(seed, "more") % 3 != 0) _addStake(v, MIN_STAKE, "added stake while in jail");
                return;
            }
            if (staked[v] - leaving[v] >= MIN_STAKE) {
                _must(v, address(stake), back, "R2: could not come back after jail");
                jailedUntil[v] = 0;
                _note("back from jail");
                return;
            }
        }
        if (leaving[v] > 0) {
            // Someone on the way out who adds stake is still on the way out.
            if (_roll(seed, "more") % 6 == 0) _addStake(v, MIN_STAKE, "added stake while leaving");
            if (staked[v] > leaving[v]) {
                _mustFail(
                    v,
                    address(stake),
                    abi.encodeCall(stake.unstake, (1)),
                    DinValidatorStake.PendingWithdrawalExists.selector,
                    "R2: a second request to leave wiped out the first"
                );
            }
            bytes memory out = abi.encodeCall(stake.claimUnstaked, ());
            if (nowTs < leaveAt[v]) {
                _mustFail(
                    v, address(stake), out, DinValidatorStake.WithdrawalNotReady.selector, "R2: stake left too early"
                );
            } else {
                _withdraw(v);
            }
            return;
        }
        uint256 r = _roll(seed, "kind") % 20;
        if (staked[v] < 2 * MIN_STAKE || r < 3) {
            _addStake(v, MIN_STAKE + _roll(seed, "extra") % (3 * MIN_STAKE), "staked");
        } else if (r == 3) {
            // Leaving is each person's choice, even in the middle of a round.
            uint256 amount = seed % 2 == 0 ? staked[v] : 1 + _roll(seed, "part") % staked[v];
            _must(v, address(stake), abi.encodeCall(stake.unstake, (amount)), "R2: someone was not allowed to leave");
            leaving[v] = amount;
            leaveAt[v] = nowTs + 7 days;
            _clearJail(v);
            _note("asked to leave");
        }
    }

    function _addStake(address v, uint256 amount, string memory what) internal {
        if (token.balanceOf(v) < amount) {
            minted += _buy(v, 0.001 ether);
            ethIn += 0.001 ether;
        }
        _stake(v, amount);
        assertEq(stake.isValidatorActive(v), _canWork(v), "R2: someone may work who shouldn't, or the reverse");
        _note(what);
    }

    function _withdraw(address v) internal {
        uint256 before = token.balanceOf(v);
        uint256 amount = leaving[v];
        _must(v, address(stake), abi.encodeCall(stake.claimUnstaked, ()), "R2: stake was not given back");
        assertEq(token.balanceOf(v) - before, amount, "R2: wrong amount of stake given back");
        staked[v] -= amount;
        leaving[v] = 0;
        leaveAt[v] = 0;
        _clearJail(v);
        _note("left with their stake");
    }

    // ── Pay ──────────────────────────────────────────────────────────────────

    function _anyone(uint256 seed) internal view returns (address) {
        uint256 i = seed % (VALIDATORS + CLIENTS + 1);
        if (i < VALIDATORS) return validators[i];
        if (i < VALIDATORS + CLIENTS) return clients[i - VALIDATORS];
        return outsider;
    }

    /// @dev What this person earned in this round, from the published rules.
    function _earned(uint256 m, uint256 gi, address who) internal view returns (uint256 sum) {
        Round storage r = rounds[m][gi];
        for (uint256 i = 0; i < r.approved.length; i++) {
            uint256 u = r.approved[i];
            if (r.clients[u] == who) sum += (r.clientPool * r.median[u]) / r.totalApprovedScore;
        }
        if (r.totalScoresGiven > 0) sum += (r.auditorPool * r.scoresGiven[who]) / r.totalScoresGiven;
        if (r.totalBatchesDone > 0) sum += (r.aggregatorPool * r.batchesDone[who]) / r.totalBatchesDone;
    }

    function _collect(uint256 m, uint256 gi, address who) internal {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        bytes memory data = abi.encodeCall(x.ta.claimReward, (gi));
        if (!r.ended) {
            _mustFail(who, address(x.ta), data, TA_RewardsNotSettled.selector, "R7: paid before the round ended");
            return;
        }
        if (r.claimed[who]) {
            _mustFail(who, address(x.ta), data, TA_RewardAlreadyClaimed.selector, "R7: paid twice");
            _note("second claim refused");
            return;
        }
        uint256 amount = _earned(m, gi, who);
        if (amount == 0) {
            _mustFail(who, address(x.ta), data, TA_NoRewardEarned.selector, "R7: paid for nothing");
            return;
        }
        _must(who, address(x.ta), data, "R7: someone could not collect their pay");
        r.claimed[who] = true;
        r.paid += amount;
        payOwed[m][who] += amount;
        assertEq(x.ta.claimable(who), payOwed[m][who], "R7: the pay is not the share earned");
        assertLe(r.paid, r.clientPool + r.auditorPool + r.aggregatorPool, "R7: more paid out than the round held");
        if (gi % 2 == 0) _cashOut(m, who);
    }

    function _cashOut(uint256 m, address who) internal {
        uint256 amount = payOwed[m][who];
        DINTaskAuditor ta = models[m].ta;
        bytes memory data = abi.encodeCall(ta.claimRewards, ());
        if (amount == 0) {
            _mustFail(who, address(ta), data, TA_NoRewardsToClaim.selector, "R7: paid for nothing");
            return;
        }
        uint256 before = token.balanceOf(who);
        _must(who, address(ta), data, "R7: earned pay could not be taken out");
        assertEq(token.balanceOf(who) - before, amount, "R7: wrong amount paid out");
        payOwed[m][who] = 0;
        cashedOut[who] += amount;
        models[m].auditorHolds -= amount;
        _note("paid");
    }

    // ── Challenges to a combined result ──────────────────────────────────────

    function _openResultDispute(uint256 seed) internal {
        uint256 m = _pick(seed, "model", models.length);
        // People who recompute a result notice a false one, so look for that first.
        for (uint256 i = 0; i < live.length; i++) {
            if (_falseResult(live[i]) != 0) m = live[i];
        }
        Model storage x = models[m];
        uint256 gi = x.tc.GI();
        if (gi == 0) return;
        Round storage r = rounds[m][gi];
        bool tier2 = r.hasT2 && _pick(seed, "t2", 2) == 0;
        if (!tier2 && r.t1Batches == 0) return;
        uint256 group = tier2 ? T2 : _pick(seed, "batch", r.t1Batches);
        uint256 falseOne = _falseResult(m);
        if (falseOne != 0) group = falseOne == T2 ? T2 : falseOne - 1;
        tier2 = group == T2;
        address v = validators[_pick(seed, "who", VALIDATORS)];
        bytes memory data = abi.encodeCall(x.tc.openDispute, (gi, _tier(group), tier2 ? 0 : group));
        bytes4 no;
        if (!_canWork(v)) no = TC_AggregatorNotActive.selector;
        else if (r.accepted[group] == 0) no = TC_BatchNotFinalized.selector;
        else if (vm.getBlockTimestamp() > r.acceptedAt[group] + 1 days) no = TC_DisputeWindowClosed.selector;
        else if (resultDisputed[_groupKey(m, gi, group)]) no = TC_DisputeAlreadyOpen.selector;
        if (no != 0) {
            _mustFail(v, address(x.tc), data, no, "R10: a challenge that should have been refused");
            return;
        }
        _haveBond(v);
        _must(v, address(x.tc), data, "R5: a fair challenge was refused");
        x.coordinatorHolds += 100 ether;
        resultDisputed[_groupKey(m, gi, group)] = true;
        address[] memory none;
        resultDisputes.push(
            ResultDispute({
                model: m,
                gi: gi,
                group: group,
                challenger: v,
                bond: 100 ether,
                seedBlock: vm.getBlockNumber() + 7,
                deadline: 0,
                fresh: none,
                refused: 0,
                stage: 1,
                seeded: false
            })
        );
        _note("result challenged");
    }

    /// @dev 0 if no accepted result of the current round is false and open to a
    ///      challenge; otherwise T2, or the T1 batch number plus one.
    function _falseResult(uint256 m) internal view returns (uint256) {
        uint256 gi = models[m].tc.GI();
        Round storage r = rounds[m][gi];
        for (uint256 b = 0; b < r.t1Batches; b++) {
            if (_isFalse(r, b) && !resultDisputed[_groupKey(m, gi, b)]) return b + 1;
        }
        return r.hasT2 && _isFalse(r, T2) && !resultDisputed[_groupKey(m, gi, T2)] ? T2 : 0;
    }

    function _isFalse(Round storage r, uint256 group) internal view returns (bool) {
        return r.accepted[group] != 0 && r.accepted[group] != r.truthResult[group];
    }

    function _tier(uint256 group) internal pure returns (DINTaskCoordinator.TierKind) {
        return group == T2 ? DINTaskCoordinator.TierKind.Tier2 : DINTaskCoordinator.TierKind.Tier1;
    }

    function _haveBond(address v) internal {
        if (token.balanceOf(v) >= 100 ether) return;
        minted += _buy(v, 0.001 ether);
        ethIn += 0.001 ether;
    }

    /// @dev The owner rules on the challenge truthfully here. An owner who
    ///      doesn't is a trust the white paper admits (section 6) and #181.
    function _resultDisputeMoves(uint256 i, uint256 seed) internal {
        ResultDispute storage d = resultDisputes[i];
        Model storage x = models[d.model];
        Round storage r = rounds[d.model][d.gi];
        uint256 batch = d.group == T2 ? 0 : d.group;
        bool wrong = r.accepted[d.group] != r.truthResult[d.group];

        if (d.stage == 3) {
            _nothingMoreToRule(d, batch);
            uint256 owed = bondOwed[d.model][d.challenger];
            bytes memory claim = abi.encodeCall(x.tc.claimDisputeBond, ());
            if (owed == 0) {
                _mustFail(d.challenger, address(x.tc), claim, TC_NoBondClaimable.selector, "R1: a bond paid twice");
                return;
            }
            uint256 before = token.balanceOf(d.challenger);
            _must(d.challenger, address(x.tc), claim, "R1: a bond was not given back");
            assertEq(token.balanceOf(d.challenger) - before, owed, "R1: wrong bond given back");
            bondOwed[d.model][d.challenger] = 0;
            x.coordinatorHolds -= owed;
            _note("bond given back");
            return;
        }

        if (d.stage == 1 && !d.seeded) {
            bytes memory fix = abi.encodeCall(x.tc.lockDisputeSeed, (d.gi, _tier(d.group), batch));
            if (vm.getBlockNumber() <= d.seedBlock) {
                _mustFail(
                    outsider,
                    address(x.tc),
                    fix,
                    TC_DisputeSeedBlockNotMined.selector,
                    "R9: a draw was fixed before its block existed"
                );
                _mustFail(
                    x.owner,
                    address(x.tc),
                    abi.encodeCall(x.tc.resolveDispute, (d.gi, _tier(d.group), batch, true)),
                    TC_DisputeSeedNotLocked.selector,
                    "R9: a recount was ordered before the draw"
                );
                vm.roll(d.seedBlock + 1);
            }
            bool late = vm.getBlockNumber() > d.seedBlock + 256;
            _must(outsider, address(x.tc), fix, "R5: nobody could fix the draw for a challenge");
            (,,,,,,,, bytes32 seed_) = x.tc.disputes(d.gi, _tier(d.group), batch);
            if (late) {
                assertEq(seed_, bytes32(0), "R9: an old block was used");
                d.seedBlock = vm.getBlockNumber() + 7;
            } else {
                assertEq(
                    seed_,
                    keccak256(abi.encodePacked(blockhash(d.seedBlock), d.gi, uint8(_tier(d.group)), batch)),
                    "R9: the draw does not come from the announced block"
                );
                d.seeded = true;
                _mustFail(
                    outsider,
                    address(x.tc),
                    fix,
                    TC_DisputeSeedAlreadyLocked.selector,
                    "R9: a draw was made twice"
                );
            }
            return;
        }

        if (d.stage == 1) {
            // Sometimes the owner grants a recount before ruling against the challenge.
            bool recount = wrong || _pick(seed, "recount", 2) == 0;
            bytes memory data = abi.encodeCall(x.tc.resolveDispute, (d.gi, _tier(d.group), batch, recount));
            if (recount && _spare(r, d.group) < 3) {
                _mustFail(
                    x.owner, address(x.tc), data, TC_NotEnoughValidators.selector, "R9: a recount without fresh people"
                );
                _note("recount not possible right now: too few people to draw");
                d.refused++;
                return;
            }
            _must(x.owner, address(x.tc), data, "R5: the owner could not rule on a challenge");
            if (!recount) {
                d.stage = 3;
                x.coordinatorHolds -= d.bond;
                _forfeit(d.bond);
                _note("challenge rejected");
                return;
            }
            d.stage = 2;
            d.deadline = vm.getBlockTimestamp() + 2 days;
            (,,,,,,,, bytes32 draw) = x.tc.disputes(d.gi, _tier(d.group), batch);
            address[] memory order = _shuffled(r.aggregators, draw);
            uint256 at;
            for (uint256 j = 0; j < 3; j++) {
                address f = x.tc.reEvaluationAssignees(d.gi, _tier(d.group), batch, j);
                // The first three in the draw's order who can work and weren't in the batch.
                while (!_canWork(order[at]) || _in(order[at], r.seats[d.group])) at++;
                assertEq(f, order[at++], "R9: the recount group doesn't follow the draw");
                assertTrue(_in(f, r.aggregators) && _canWork(f), "R9: a stranger was drawn for the recount");
                assertFalse(_in(f, r.seats[d.group]), "R9: the accused were drawn for their own recount");
                assertFalse(_in(f, d.fresh), "R9: one person drawn twice for a recount");
                d.fresh.push(f);
            }
            _note("recount ordered");
            return;
        }

        bytes memory expire = abi.encodeCall(x.tc.expireDispute, (d.gi, _tier(d.group), batch));
        if (vm.getBlockTimestamp() > d.deadline) {
            _must(outsider, address(x.tc), expire, "R5: an overdue recount could not be closed");
            bondOwed[d.model][d.challenger] += d.bond;
            for (uint256 j = 0; j < 3; j++) _penalize(d.fresh[j], MIN_STAKE);
            _note("known unfair penalty: recount group had no way to answer (#181)");
        } else {
            _mustFail(outsider, address(x.tc), expire, TC_ResolutionWindowOpen.selector, "R10: a recount cut short");
            _must(
                x.owner,
                address(x.tc),
                abi.encodeCall(x.tc.settleRecomputation, (d.gi, _tier(d.group), batch, wrong)),
                "R5: the owner could not close a recount"
            );
            if (wrong) {
                bondOwed[d.model][d.challenger] += d.bond;
                for (uint256 j = 0; j < 3; j++) {
                    address a = r.seats[d.group][j];
                    if (r.openResult[_k(a, d.group)] != r.accepted[d.group]) continue;
                    _penalize(a, MIN_STAKE);
                }
                _note("false result proven");
            } else {
                x.coordinatorHolds -= d.bond;
                _forfeit(d.bond);
                _note("recount confirmed the result");
            }
        }
        d.stage = 3;
        _checkStakes("R4: penalties after a challenge are wrong");
    }

    /// @dev A closed challenge stays closed: no second penalty, no second bond.
    function _nothingMoreToRule(ResultDispute storage d, uint256 batch) internal {
        Model storage x = models[d.model];
        DINTaskCoordinator.TierKind t = _tier(d.group);
        string memory why = "R1: a closed challenge was ruled on again";
        for (uint256 i = 0; i < 2; i++) {
            _mustFail(
                x.owner,
                address(x.tc),
                abi.encodeCall(x.tc.resolveDispute, (d.gi, t, batch, i == 1)),
                TC_DisputeAlreadyResolved.selector,
                why
            );
            _mustFail(
                x.owner,
                address(x.tc),
                abi.encodeCall(x.tc.settleRecomputation, (d.gi, t, batch, i == 1)),
                d.deadline == 0 ? TC_DisputeNotAwaitingRecomputation.selector : TC_DisputeAlreadyFinalized.selector,
                why
            );
        }
        _mustFail(
            outsider,
            address(x.tc),
            abi.encodeCall(x.tc.expireDispute, (d.gi, t, batch)),
            d.deadline == 0 ? TC_DisputeNotAwaitingRecomputation.selector : TC_DisputeAlreadyFinalized.selector,
            why
        );
        _note("closed challenge stayed closed");
    }

    function _spare(Round storage r, uint256 group) internal view returns (uint256 n) {
        for (uint256 i = 0; i < r.aggregators.length; i++) {
            if (_canWork(r.aggregators[i]) && !_in(r.aggregators[i], r.seats[group])) n++;
        }
    }

    // ── Challenges to test data ──────────────────────────────────────────────

    function _dataDispute(uint256 m, uint256 seed) internal {
        Model storage x = models[m];
        uint256 gi = x.tc.GI();
        if (gi == 0) return;
        Round storage r = rounds[m][gi];
        if (r.auditBatches == 0) return;
        uint256 b = _pick(seed, "batch", r.auditBatches);
        DataDispute storage d = dataDisputes[_groupKey(m, gi, b)];
        address a = r.auditSeats[b][_pick(seed, "who", 3)];
        bytes memory data = abi.encodeCall(x.ta.openTestDataDispute, (gi, b));
        if (d.active) {
            _mustFail(
                a,
                address(x.ta),
                data,
                r.ended ? TA_RewardsAlreadySettled.selector : TA_DisputeAlreadyActive.selector,
                "R1: a second challenge took the place of the first"
            );
            _dataStays(m, gi, b, d.version);
            return _dataDisputeMoves(m, gi, b, seed);
        }
        if (d.awaitingNewData) {
            _mustFail(
                a,
                address(x.ta),
                data,
                r.ended ? TA_RewardsAlreadySettled.selector : TA_BatchPendingReassignment.selector,
                "R1: one fault was charged twice"
            );
            _must(
                x.owner,
                address(x.ta),
                abi.encodeCall(
                    x.ta.reassignAuditTestDataset,
                    (gi, b, hex"c1d1", _wrappedKeys(), _commitment(m, gi, b, ++d.version))
                ),
                "R5: the owner could not replace test data"
            );
            _checkTestData(m, gi, b, d.version);
            d.awaitingNewData = false;
            _dataStays(m, gi, b, d.version);
            _note("test data replaced");
            return;
        }
        _mustFail(outsider, address(x.ta), data, TA_NotAssignedAuditor.selector, "R10: a stranger challenged");
        if (r.ended) {
            _mustFail(a, address(x.ta), data, TA_RewardsAlreadySettled.selector, "R10: a challenge after the end");
            return;
        }
        if (x.tc.GIstate() == GIstates.AuditorsBatchesCreated) return;
        _haveBond(a);
        _must(a, address(x.ta), data, "R5: an auditor's challenge was refused");
        x.auditorHolds += 100 ether;
        d.challenger = a;
        d.bond = 100 ether;
        d.expires = vm.getBlockNumber() + 7200;
        d.active = true;
        _note("test data challenged");
    }

    /// @dev Once scoring is being prepared, the owner can replace test data only
    ///      after losing a challenge, and then once.
    function _dataStays(uint256 m, uint256 gi, uint256 b, uint256 version) internal {
        Model storage x = models[m];
        string memory why = "R10: the owner swapped the test data";
        bytes32 other = _commitment(m, gi, b, version + 100);
        _mustFail(
            x.owner,
            address(x.ta),
            abi.encodeCall(x.ta.assignAuditTestDataset, (gi, b, hex"c1d2", _wrappedKeys(), other)),
            TA_CannotAssignTestData.selector,
            why
        );
        _mustFail(
            x.owner,
            address(x.ta),
            abi.encodeCall(x.ta.reassignAuditTestDataset, (gi, b, hex"c1d2", _wrappedKeys(), other)),
            TA_NoActiveDispute.selector,
            why
        );
        _checkTestData(m, gi, b, version);
        _note("swapping test data refused");
    }

    function _dataDisputeMoves(uint256 m, uint256 gi, uint256 b, uint256 seed) internal {
        Model storage x = models[m];
        DataDispute storage d = dataDisputes[_groupKey(m, gi, b)];
        uint256 how = _pick(seed, "answer", 3);
        bytes memory close = abi.encodeCall(x.ta.closeExpiredDispute, (gi, b));
        if (how == 2) {
            // The owner says nothing.
            if (vm.getBlockNumber() <= d.expires) {
                // Even in the last block the owner may still answer.
                vm.roll(d.expires);
                _mustFail(outsider, address(x.ta), close, TA_DisputeWindowClosed.selector, "R10: closed too early");
                vm.roll(d.expires + 1);
                vm.warp(vm.getBlockTimestamp() + 4 hours);
            }
        }
        bool upheld;
        uint256 purse = token.balanceOf(d.challenger);
        if (vm.getBlockNumber() > d.expires) {
            _mustFail(
                x.owner,
                address(x.ta),
                abi.encodeCall(
                    x.ta.resolveTestDataDispute, (gi, b, _dataKey(m, gi, b, d.version), keccak256("test data"))
                ),
                TA_DisputeWindowClosed.selector,
                "R10: the owner answered after the time was up"
            );
            _must(outsider, address(x.ta), close, "R5: silence could not be held against the owner");
            upheld = true;
        } else {
            bytes memory key = _dataKey(m, gi, b, d.version + how); // how = 0 is the real key
            _mustFail(
                d.challenger,
                address(x.ta),
                abi.encodeCall(x.ta.resolveTestDataDispute, (gi, b, key, keccak256("test data"))),
                bytes4(keccak256("OwnableUnauthorizedAccount(address)")),
                "R10: a challenger ruled on their own challenge"
            );
            _must(
                x.owner,
                address(x.ta),
                abi.encodeCall(x.ta.resolveTestDataDispute, (gi, b, key, keccak256("test data"))),
                "R5: the owner could not answer a challenge"
            );
            upheld = how != 0;
        }
        x.auditorHolds -= d.bond;
        assertEq(token.balanceOf(d.challenger) - purse, upheld ? d.bond : 0, "R1: the challenger's bond went astray");
        d.active = false;
        if (upheld) {
            d.awaitingNewData = true;
            Round storage r = rounds[m][gi];
            // Once the round's money is shared out there is nothing left to cut.
            uint256 cut = r.ended ? 0 : (r.pool * 2500) / 10_000;
            if (r.ended) _note("no penalty for the owner: the round was settled first");
            r.pool -= cut;
            x.auditorHolds -= cut;
            _forfeit(cut);
            _note("test data challenge upheld");
        } else {
            _forfeit(d.bond);
            _note("test data challenge rejected");
        }
        _mustFail(
            x.owner,
            address(x.ta),
            abi.encodeCall(x.ta.resolveTestDataDispute, (gi, b, hex"00", 0)),
            TA_NoActiveDispute.selector,
            "R1: a closed challenge was ruled on again"
        );
        _mustFail(outsider, address(x.ta), close, TA_NoActiveDispute.selector, "R1: a closed challenge was closed again");
    }

    // ── Shared contracts ─────────────────────────────────────────────────────

    /// @dev Of each sweep, 5% goes to the treasury and 95% is kept for validators.
    function _sweep() internal {
        uint256 a = address(platform).balance;
        uint256 b = address(registry).balance;
        vm.startPrank(rep);
        platform.sweepFeesToRouter();
        registry.sweepFeesToRouter();
        vm.stopPrank();
        sweptShop += a;
        sweptRegistry += b;
        treasuryEth += (a * 500) / 10_000 + (b * 500) / 10_000;
        validatorEth += (a * 9500) / 10_000 + (b * 9500) / 10_000;
        _note("fees moved to the router");
    }

    // ── Things nobody may do ─────────────────────────────────────────────────

    function _tryForbidden(uint256 m, uint256 seed) internal {
        Model storage x = models[m];
        uint256 gi = x.tc.GI();
        uint256 what = _pick(seed, "forbidden", 12);
        address v = _pick(seed, "whose", 3) == 0 ? x.owner : _anyone(_roll(seed, "who"));
        // A few of the list each time; test_nobodyUsesAnothersPower tries it all.
        _tryPowers(m, v, _roll(seed, "power"), 12);
        _note("forbidden things tried");
        if (what == 0) {
            _joinAtTheWrongTime(m, gi);
        } else if (what == 1) {
            _mustFail(
                outsider,
                address(emission),
                abi.encodeCall(emission.fundGI, (gi + 1, address(x.tc))),
                DinEmission.UnregisteredTaskAuditor.selector,
                "R12: issuance went to a contract nobody approved"
            );
        } else if (what == 2) {
            if (gi > 0 && x.tc.GIstate() != GIstates.LMSstarted) {
                _mustFail(
                    outsider,
                    address(x.ta),
                    abi.encodeCall(x.ta.submitLocalModel, (bytes32(uint256(1)), gi)),
                    TA_LMSubmissionsNotOpen.selector,
                    "R10: an update outside its phase"
                );
            }
        } else if (what == 3) {
            bool over = gi > 0 && rounds[m][gi].ended;
            _mustFail(
                x.owner,
                address(x.ta),
                abi.encodeCall(x.ta.depositRewards, (over ? gi : 0, 1 ether)),
                over ? TA_RewardsAlreadySettled.selector : TA_InvalidRewardGI.selector,
                "R1: money taken for a round that can't use it"
            );
        } else if (what == 4) {
            _mustFail(
                x.owner,
                address(x.tc),
                abi.encodeWithSignature("startGI(uint256)", gi + 2),
                _betweenRounds(x.tc) ? TC_WrongGI.selector : TC_GICannotBeStarted.selector,
                "R10: a round was skipped"
            );
        } else if (what == 5) {
            if (gi > 0 && x.tc.GIstate() != GIstates.AggregatorsSlashed) {
                _mustFail(
                    x.owner,
                    address(x.tc),
                    abi.encodeCall(x.tc.endGI, (gi)),
                    TC_NotReadyToEndGI.selector,
                    "R10: a round ended early"
                );
            }
        } else if (what == 6) {
            if (gi > 0) _release(m, gi);
            if (gi > 0) _drawStaysFixed(m, gi);
            if (gi > 0) _otherRounds(m, gi, seed);
        } else if (what < 9) {
            _phaseOutOfOrder(m, gi, seed);
        } else {
            _tryStealSeat(m, gi, v);
        }
    }

    /// @dev A step of the owner's, the only state it may be taken in, and the
    ///      refusal it must get in any other.
    struct Phase {
        bytes4 step;
        GIstates allowed;
        bytes4 no;
    }

    /// @dev Even the owner can't skip ahead or go back. startGI and endGI are
    ///      tried separately, in _tryForbidden.
    function _phaseOutOfOrder(uint256 m, uint256 gi, uint256 seed) internal {
        if (gi == 0) return;
        for (uint256 i = 0; i < 4; i++) _tryPhase(m, gi, _pick(seed, vm.toString(i), 20));
    }

    function _tryPhase(uint256 m, uint256 gi, uint256 i) internal {
        Model storage x = models[m];
        Phase[20] memory all = [
            Phase(x.tc.startDINaggregatorsRegistration.selector, GIstates.GIstarted, TC_AggregatorsRegistrationCannotBeStarted.selector),
            Phase(x.tc.closeDINaggregatorsRegistration.selector, GIstates.DINaggregatorsRegistrationStarted, TC_AggregatorsRegistrationCannotBeFinished.selector),
            Phase(x.tc.startDINauditorsRegistration.selector, GIstates.DINaggregatorsRegistrationClosed, TC_AuditorsRegistrationCannotBeStarted.selector),
            Phase(x.tc.closeDINauditorsRegistration.selector, GIstates.DINauditorsRegistrationStarted, TC_AuditorsRegistrationCannotBeFinished.selector),
            Phase(x.tc.startLMsubmissions.selector, GIstates.DINauditorsRegistrationClosed, TC_LMSubmissionsCannotBeStarted.selector),
            Phase(x.tc.closeLMsubmissions.selector, GIstates.LMSstarted, TC_LMSubmissionsNotStarted.selector),
            Phase(x.tc.createAuditorsBatches.selector, GIstates.AuditSeedLocked, TC_AuditSeedNotLocked.selector),
            Phase(x.tc.setTestDataAssignedFlag.selector, GIstates.AuditorsBatchesCreated, TC_CannotSetTestDataAssignedFlag.selector),
            Phase(x.tc.startLMsubmissionsEvaluation.selector, GIstates.AuditTestDataAssigned, TC_LMEvalCannotBeStarted.selector),
            Phase(x.tc.startLMsubmissionsEvaluationReveal.selector, GIstates.LMSevaluationStarted, TC_RevealCannotBeStarted.selector),
            Phase(x.tc.closeLMsubmissionsEvaluation.selector, GIstates.LMSevaluationRevealStarted, TC_LMEvalCannotBeFinished.selector),
            Phase(x.tc.autoCreateTier1AndTier2.selector, GIstates.AggSeedLocked, TC_AggSeedNotLocked.selector),
            Phase(x.tc.startT1Aggregation.selector, GIstates.T1nT2Bcreated, TC_NotReadyForT1Aggregation.selector),
            Phase(x.tc.startT1AggregationReveal.selector, GIstates.T1AggregationStarted, TC_T1RevealCannotBeStarted.selector),
            Phase(x.tc.finalizeT1Aggregation.selector, GIstates.T1AggregationRevealStarted, TC_NotReadyToFinalizeT1.selector),
            Phase(x.tc.startT2Aggregation.selector, GIstates.T1AggregationDone, TC_NotReadyForT2Aggregation.selector),
            Phase(x.tc.startT2AggregationReveal.selector, GIstates.T2AggregationStarted, TC_T2RevealCannotBeStarted.selector),
            Phase(x.tc.finalizeT2Aggregation.selector, GIstates.T2AggregationRevealStarted, TC_NotReadyToFinalizeT2.selector),
            Phase(x.tc.slashAuditors.selector, GIstates.T2AggregationDone, TC_NotReadyToSlashAuditors.selector),
            Phase(x.tc.slashAggregators.selector, GIstates.AuditorsSlashed, TC_NotReadyToSlashAggregators.selector)
        ];
        if (x.tc.GIstate() == all[i].allowed) return;
        _mustFail(
            x.owner,
            address(x.tc),
            all[i].step == x.tc.setTestDataAssignedFlag.selector
                ? abi.encodeCall(x.tc.setTestDataAssignedFlag, (gi, true))
                : abi.encodeWithSelector(all[i].step, gi),
            all[i].no,
            "R10: a phase was opened out of order"
        );
        _note(string.concat("step out of order refused: ", vm.toString(i)));
    }

    /// @dev The setting-up is done once, and the new model's score has its moment.
    function _setUpIsOver(uint256 m, uint256 gi) internal {
        DINTaskCoordinator tc = models[m].tc;
        address t = address(tc);
        address o = models[m].owner;
        string memory why = "R10: a running model was set up again";
        _mustFail(
            o,
            t,
            abi.encodeCall(tc.setGenesisModelIpfsHash, (bytes32(uint256(5)))),
            TC_GenesisModelHashCannotBeSet.selector,
            why
        );
        _mustFail(
            o,
            t,
            abi.encodeCall(tc.setDINTaskAuditorContract, (outsider)),
            TC_TaskAuditorContractCannotBeSet.selector,
            why
        );
        _mustFail(
            o, t, abi.encodeCall(tc.setDINTaskCoordinatorAsSlasher, ()), TC_CoordinatorCannotBeSetAsSlasher.selector, why
        );
        _mustFail(o, t, abi.encodeCall(tc.setDINTaskAuditorAsSlasher, ()), TC_AuditorCannotBeSetAsSlasher.selector, why);
        if (tc.GIstate() == GIstates.T2AggregationDone) return;
        _mustFail(
            o,
            t,
            abi.encodeCall(tc.setTier2Score, (gi, 5)),
            TC_NotReadyToSetTier2Score.selector,
            "R10: the new model was scored outside its phase"
        );
    }

    /// @dev Everything that belongs to the current round is refused for the one
    ///      before it and the one after it.
    function _otherRounds(uint256 m, uint256 gi, uint256 seed) internal {
        Model storage x = models[m];
        _setUpIsOver(m, gi);
        uint256 other = _pick(seed, "side", 2) == 0 ? gi + 1 : gi - 1;
        string memory why = "R10: something was done for another round";
        bytes4[23] memory calls = [
            x.tc.startDINaggregatorsRegistration.selector,
            x.tc.registerDINaggregator.selector,
            x.tc.closeDINaggregatorsRegistration.selector,
            x.tc.startDINauditorsRegistration.selector,
            x.tc.closeDINauditorsRegistration.selector,
            x.tc.startLMsubmissions.selector,
            x.tc.closeLMsubmissions.selector,
            x.tc.createAuditorsBatches.selector,
            x.tc.startLMsubmissionsEvaluation.selector,
            x.tc.startLMsubmissionsEvaluationReveal.selector,
            x.tc.closeLMsubmissionsEvaluation.selector,
            x.tc.autoCreateTier1AndTier2.selector,
            x.tc.startT1Aggregation.selector,
            x.tc.startT1AggregationReveal.selector,
            x.tc.finalizeT1Aggregation.selector,
            x.tc.startT2Aggregation.selector,
            x.tc.startT2AggregationReveal.selector,
            x.tc.finalizeT2Aggregation.selector,
            x.tc.slashAuditors.selector,
            x.tc.slashAggregators.selector,
            x.tc.endGI.selector,
            x.tc.lockAggSeed.selector,
            x.tc.lockAuditSeed.selector
        ];
        for (uint256 i = 0; i < calls.length; i++) {
            _mustFail(x.owner, address(x.tc), abi.encodeWithSelector(calls[i], other), TC_WrongGI.selector, why);
        }
        bytes[6] memory more = [
            abi.encodeCall(x.tc.setTestDataAssignedFlag, (other, true)),
            abi.encodeCall(x.tc.setTier2Score, (other, 5)),
            abi.encodeCall(x.tc.commitT1Aggregation, (other, 0, keccak256("x"))),
            abi.encodeCall(x.tc.commitT2Aggregation, (other, 0, keccak256("x"))),
            abi.encodeCall(x.tc.revealT1Aggregation, (other, 0, keccak256("x"), 0)),
            abi.encodeCall(x.tc.revealT2Aggregation, (other, 0, keccak256("x"), 0))
        ];
        for (uint256 i = 0; i < more.length; i++) {
            _mustFail(x.owner, address(x.tc), more[i], TC_WrongGI.selector, why);
        }
        bytes[4] memory auditors = [
            abi.encodeCall(x.ta.registerDINAuditor, (other)),
            abi.encodeCall(x.ta.submitLocalModel, (keccak256("x"), other)),
            abi.encodeCall(x.ta.assignAuditTestDataset, (other, 0, hex"00", _wrappedKeys(), 0)),
            abi.encodeCall(x.ta.reassignAuditTestDataset, (other, 0, hex"00", _wrappedKeys(), 0))
        ];
        for (uint256 i = 0; i < auditors.length; i++) {
            _mustFail(x.owner, address(x.ta), auditors[i], TA_WrongGI.selector, why);
        }
        bytes[5] memory paired = [
            abi.encodeCall(x.ta.createAuditorsBatches, (other, bytes32(uint256(1)))),
            abi.encodeCall(x.ta.setTestDataAssignedFlag, (other, true)),
            abi.encodeCall(x.ta.finalizeEvaluation, (other)),
            abi.encodeCall(x.ta.slashAuditors, (other)),
            abi.encodeCall(x.ta.settleRewards, (other, 1))
        ];
        for (uint256 i = 0; i < paired.length; i++) {
            _mustFail(address(x.tc), address(x.ta), paired[i], TA_WrongGI.selector, why);
        }
        _mustFail(
            x.owner,
            address(x.tc),
            abi.encodeCall(x.tc.releaseGIRegistrationSlots, (gi + 1)),
            TC_GINotEnded.selector,
            "R8: places given back for a round to come"
        );
        _note("other rounds left alone");
        // Someone who had a seat in the last round comes back to it.
        if (gi < 2 || rounds[m][gi - 1].auditBatches == 0) return;
        address a = rounds[m][gi - 1].auditSeats[0][_pick(seed, "late", 3)];
        uint256 u = rounds[m][gi - 1].auditUpdates[0][0];
        _mustFail(
            a,
            address(x.ta),
            abi.encodeCall(x.ta.commitAuditScore, (gi - 1, 0, u, keccak256("x"))),
            TA_WrongGI.selector,
            why
        );
        _mustFail(
            a,
            address(x.ta),
            abi.encodeCall(x.ta.revealAuditScore, (gi - 1, 0, u, 50, true, _salt(a))),
            TA_WrongGI.selector,
            why
        );
        _note("an old seat was refused");
    }

    function _joinAtTheWrongTime(uint256 m, uint256 gi) internal {
        Model storage x = models[m];
        GIstates s = x.tc.GIstate();
        if (gi == 0) return;
        for (uint256 i = 0; i < VALIDATORS; i++) {
            address v = validators[i];
            if (!_canWork(v) || _in(v, rounds[m][gi].aggregators) || _in(v, rounds[m][gi].auditors)) continue;
            if (s != GIstates.DINaggregatorsRegistrationStarted) {
                _mustFail(
                    v,
                    address(x.tc),
                    abi.encodeCall(x.tc.registerDINaggregator, (gi)),
                    TC_AggregatorsRegistrationNotOpen.selector,
                    "R10: someone joined outside sign-up time"
                );
            }
            if (s != GIstates.DINauditorsRegistrationStarted) {
                _mustFail(
                    v,
                    address(x.ta),
                    abi.encodeCall(x.ta.registerDINAuditor, (gi)),
                    TA_AuditorRegistrationNotOpen.selector,
                    "R10: someone joined outside sign-up time"
                );
            }
            return;
        }
    }

    /// @notice Every restricted function, as three kinds of stranger.
    function tryEveryPower() external returns (uint256 tried) {
        for (uint256 m = 0; m < models.length; m++) {
            tried += _tryPowers(m, validators[0], 0, 1);
            tried += _tryPowers(m, clients[0], 0, 1);
            tried += _tryPowers(m, models[m].owner, 0, 1);
        }
    }

    function _betweenRounds(DINTaskCoordinator tc) internal view returns (bool) {
        GIstates s = tc.GIstate();
        return s == GIstates.GIended || s == GIstates.GenesisModelCreated;
    }

    /// @dev Someone tries to answer in place of the people drawn for the job,
    ///      or to use another person's sealed answer.
    function _tryStealSeat(uint256 m, uint256 gi, address v) internal {
        Model storage x = models[m];
        if (gi == 0) return;
        Round storage r = rounds[m][gi];
        GIstates s = x.tc.GIstate();
        if (s == GIstates.LMSevaluationStarted && r.auditBatches > 0 && !_in(v, r.auditSeats[0])) {
            _mustFail(
                v,
                address(x.ta),
                abi.encodeCall(x.ta.commitAuditScore, (gi, 0, r.auditUpdates[0][0], keccak256("mine"))),
                TA_NotAssignedAuditor.selector,
                "R9: a stranger scored"
            );
            _note("seat theft refused");
        } else if (s == GIstates.T1AggregationStarted && !_in(v, r.seats[0])) {
            _mustFail(
                v,
                address(x.tc),
                abi.encodeCall(x.tc.commitT1Aggregation, (gi, 0, keccak256("mine"))),
                TC_NotBatchAggregator.selector,
                "R9: a stranger combined"
            );
            _note("seat theft refused");
        } else if (s == GIstates.T1AggregationStarted && _in(v, r.seats[0]) && _canWork(v)) {
            // Too early to open: the others are still sealing.
            _mustFail(
                v,
                address(x.tc),
                abi.encodeCall(x.tc.revealT1Aggregation, (gi, 0, r.truthResult[0], _salt(v))),
                TC_T1RevealPhaseNotOpen.selector,
                "R10: a result was opened while others were sealing"
            );
        } else if (s == GIstates.T2AggregationStarted && r.hasT2 && !_in(v, r.seats[T2])) {
            _mustFail(
                v,
                address(x.tc),
                abi.encodeCall(x.tc.commitT2Aggregation, (gi, 0, keccak256("mine"))),
                TC_NotBatchAggregator.selector,
                "R9: a stranger wrote the final model"
            );
            _note("seat theft refused");
        } else if (s == GIstates.LMSevaluationRevealStarted && r.auditBatches > 0 && !_in(v, r.auditSeats[0])) {
            _mustFail(
                v,
                address(x.ta),
                abi.encodeCall(x.ta.revealAuditScore, (gi, 0, r.auditUpdates[0][0], 50, true, _salt(v))),
                TA_NotAssignedAuditor.selector,
                "R9: a stranger scored"
            );
            _note("seat theft refused while answers are opened");
        } else if (s == GIstates.T1AggregationRevealStarted && !_in(v, r.seats[0])) {
            _mustFail(
                v,
                address(x.tc),
                abi.encodeCall(x.tc.revealT1Aggregation, (gi, 0, r.truthResult[0], _salt(v))),
                TC_NotBatchAggregator.selector,
                "R9: a stranger combined"
            );
            _note("seat theft refused while answers are opened");
        } else if (s == GIstates.T2AggregationRevealStarted && r.hasT2 && !_in(v, r.seats[T2])) {
            _mustFail(
                v,
                address(x.tc),
                abi.encodeCall(x.tc.revealT2Aggregation, (gi, 0, keccak256("mine"), _salt(v))),
                TC_NotBatchAggregator.selector,
                "R9: a stranger wrote the final model"
            );
            _note("seat theft refused while answers are opened");
        }
    }

    // ── The rules, checked after every move ──────────────────────────────────

    function checkRules() external view {
        // R1: money in equals money out plus what is still held, pot by pot.
        assertEq(token.totalSupply(), minted - burned, "R1: INZ appeared or vanished");
        assertEq(token.balanceOf(address(treasury)), toTreasury, "R1: the treasury's INZ is wrong");
        assertEq(token.balanceOf(address(emission)), 0, "R1: issuance got stuck on the way");
        uint256 everyone = token.balanceOf(address(treasury)) + token.balanceOf(address(stake))
            + token.balanceOf(owner) + token.balanceOf(outsider);
        for (uint256 m = 0; m < models.length; m++) {
            uint256 a = token.balanceOf(address(models[m].ta));
            uint256 c = token.balanceOf(address(models[m].tc));
            assertEq(a, models[m].auditorHolds, "R1: a model's pay pot is wrong");
            assertEq(c, models[m].coordinatorHolds, "R1: a model's bond pot is wrong");
            uint256 gi = models[m].tc.GI();
            assertEq(models[m].ta.giRewardPool(gi), rounds[m][gi].pool, "R1: a round's pay pot is wrong");
            everyone += a + c;
        }
        assertEq(address(platform).balance, ethIn - sweptShop, "R1: the shop's ETH is wrong");
        assertEq(address(registry).balance, registryFees - sweptRegistry, "R1: the registry's ETH is wrong");
        assertEq(address(treasury).balance, treasuryEth, "R1: the treasury's ETH is wrong");
        uint256 kept = sweptShop + sweptRegistry - treasuryEth;
        assertEq(address(router).balance, kept, "R1: the router's ETH is wrong");
        assertEq(router.accruedEth(keccak256("validatorPool")), validatorEth, "R1: the validators' share of fees is wrong");
        assertEq(router.accruedEth(keccak256("publicGoods")), kept - validatorEth, "R1: the rest of the fees is wrong");
        assertEq(platform.totalMinted(), minted, "R1: the count of INZ made is wrong");

        // R2: the stake pot is exactly what people staked, and only those with
        //     enough live stake, not leaving and not in jail, may work.
        uint256 pot;
        for (uint256 i = 0; i < VALIDATORS; i++) {
            address v = validators[i];
            pot += staked[v];
            everyone += token.balanceOf(v);
            assertEq(stake.isValidatorActive(v), _canWork(v), "R2: someone may work who shouldn't, or the reverse");
            // R8: nobody holds more places than the rounds they are really in.
            assertEq(stake.activeRegistrationCount(v), places[v], "R8: the number of places held is wrong");
        }
        assertEq(token.balanceOf(address(stake)), pot, "R2: the stake pot is wrong");
        for (uint256 i = 0; i < CLIENTS; i++) everyone += token.balanceOf(clients[i]);
        assertEq(everyone, token.totalSupply(), "R1: INZ went somewhere nobody knows");

        // R12: issuance is what the schedule says.
        assertEq(emission.totalEmitted(), issued, "R12: issuance does not match the schedule");
    }

    /// @notice The end of a run: rounds that can finish do finish, everyone is
    ///         paid, and everyone can leave with all of their stake.
    function windDown() external {
        _wake(1);
        for (uint256 m = 0; m < models.length; m++) {
            models[m].silentFor = 0;
            for (uint256 i = 0; i < 90 && !models[m].stuck && !_betweenRounds(models[m].tc); i++) {
                _step(m, _roll(uint256(runSalt), string.concat("end", vm.toString(i))));
            }
            assertTrue(models[m].stuck || _betweenRounds(models[m].tc), "R5: a round never came to an end");
            _closeDataDisputes(m);
            _payEveryone(m);
        }
        for (uint256 i = 0; i < resultDisputes.length; i++) {
            for (uint256 j = 0; j < 8 && resultDisputes[i].stage != 3; j++) _resultDisputeMoves(i, j);
            if (resultDisputes[i].stage == 3) _resultDisputeMoves(i, 0);
            else _leftOpen(resultDisputes[i]);
        }
        vm.warp(vm.getBlockTimestamp() + 8 days);
        for (uint256 i = 0; i < VALIDATORS; i++) {
            address v = validators[i];
            if (leaving[v] > 0) _withdraw(v);
            if (staked[v] == 0) continue;
            _must(v, address(stake), abi.encodeCall(stake.unstake, (staked[v])), "R2: someone was not allowed to leave");
            leaving[v] = staked[v];
            leaveAt[v] = vm.getBlockTimestamp() + 7 days;
        }
        vm.warp(vm.getBlockTimestamp() + 7 days);
        for (uint256 i = 0; i < VALIDATORS; i++) {
            if (leaving[validators[i]] > 0) _withdraw(validators[i]);
        }
        assertEq(token.balanceOf(address(stake)), 0, "R2: stake was left behind");
    }

    /// @dev A challenge may stay open only if there really is nobody to recount.
    ///      Its bond then stays where it is (#181).
    function _leftOpen(ResultDispute storage d) internal {
        assertLt(_spare(rounds[d.model][d.gi], d.group), 3, "R5: a challenge never came to an end");
        _note("challenge left open, bond locked (#181)");
    }

    function _closeDataDisputes(uint256 m) internal {
        for (uint256 gi = 1; gi <= models[m].tc.GI(); gi++) {
            for (uint256 b = 0; b < rounds[m][gi].auditBatches; b++) {
                if (dataDisputes[_groupKey(m, gi, b)].active) _dataDisputeMoves(m, gi, b, b);
            }
        }
    }

    /// @dev After everyone has collected, only rounding is left in a finished
    ///      round: less than one unit for each person and kind of work.
    function _payEveryone(uint256 m) internal {
        uint256 last = models[m].tc.GI();
        uint256 leftover;
        uint256 people;
        for (uint256 gi = 1; gi <= last; gi++) {
            Round storage r = rounds[m][gi];
            // A round that is stuck pays nobody (#222, #440).
            if (!r.ended) continue;
            if (!r.released) _release(m, gi);
            for (uint256 i = 0; i < VALIDATORS + CLIENTS; i++) {
                address who = _anyone(i);
                if (!r.claimed[who] && _earned(m, gi, who) > 0) _collect(m, gi, who);
                if (r.claimed[who]) people++;
            }
            leftover += r.clientPool + r.auditorPool + r.aggregatorPool - r.paid;
        }
        for (uint256 i = 0; i < VALIDATORS + CLIENTS; i++) {
            if (payOwed[m][_anyone(i)] > 0) _cashOut(m, _anyone(i));
        }
        assertLe(leftover, people * 3, "R7: pay was left that belongs to nobody");
    }
}
