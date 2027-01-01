// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DINTaskCoordinator} from "../../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";
import {DinEmission} from "../../src/DinEmission.sol";
import "../../src/DINShared.sol";
import {SystemPowers} from "./SystemPowers.sol";

/// @title Playing a round.
/// @notice One call to _step moves one model forward by one small step: either
///         some of the people who have a job right now do it, in random order,
///         or the model owner opens the next phase. After every step the test
///         compares the contracts with its own books.
///
///         When a round can't go on, the test must be able to say why, from a
///         short list of known reasons. Anything else is a failure.
abstract contract SystemRound is SystemPowers {
    function _step(uint256 m, uint256 seed) internal {
        Model storage x = models[m];
        if (x.stuck) return;
        if (x.silentFor > 0) {
            x.silentFor--;
            return;
        }
        uint256 gi = x.tc.GI();
        GIstates s = x.tc.GIstate();

        if (s == GIstates.GenesisModelCreated || s == GIstates.GIended) return _begin(m, gi, seed);
        Round storage r = rounds[m][gi];

        if (s == GIstates.GIstarted) {
            _open(m, abi.encodeCall(x.tc.startDINaggregatorsRegistration, (gi)));
        } else if (s == GIstates.DINaggregatorsRegistrationStarted) {
            if (_joinAll(m, gi, seed, true)) _open(m, abi.encodeCall(x.tc.closeDINaggregatorsRegistration, (gi)));
        } else if (s == GIstates.DINaggregatorsRegistrationClosed) {
            _open(m, abi.encodeCall(x.tc.startDINauditorsRegistration, (gi)));
        } else if (s == GIstates.DINauditorsRegistrationStarted) {
            if (_joinAll(m, gi, seed, false)) _open(m, abi.encodeCall(x.tc.closeDINauditorsRegistration, (gi)));
        } else if (s == GIstates.DINauditorsRegistrationClosed) {
            _open(m, abi.encodeCall(x.tc.startLMsubmissions, (gi)));
        } else if (s == GIstates.LMSstarted) {
            if (_submitAll(m, gi, seed)) {
                _open(m, abi.encodeCall(x.tc.closeLMsubmissions, (gi)));
                x.drawBlock = vm.getBlockNumber() + 7;
            }
        } else if (s == GIstates.LMSclosed) {
            _lockSeed(m, gi, seed, true);
        } else if (s == GIstates.AuditSeedLocked) {
            _drawAudit(m, gi);
        } else if (s == GIstates.AuditorsBatchesCreated) {
            _handOutTestData(m, gi, seed);
        } else if (s == GIstates.AuditTestDataAssigned) {
            if (r.auditBatches > 0) {
                _mustFail(
                    r.auditSeats[0][0],
                    address(x.ta),
                    abi.encodeCall(x.ta.commitAuditScore, (gi, 0, r.auditUpdates[0][0], keccak256("early"))),
                    TA_CommitPhaseNotOpen.selector,
                    "R10: a score was sealed before its phase"
                );
            }
            _open(m, abi.encodeCall(x.tc.startLMsubmissionsEvaluation, (gi)));
        } else if (s == GIstates.LMSevaluationStarted) {
            if (_scoreAll(m, gi, seed, false)) {
                _open(m, abi.encodeCall(x.tc.startLMsubmissionsEvaluationReveal, (gi)));
            }
        } else if (s == GIstates.LMSevaluationRevealStarted) {
            if (_scoreAll(m, gi, seed, true)) _closeScoring(m, gi);
        } else if (s == GIstates.LMSevaluationClosed) {
            _lockSeed(m, gi, seed, false);
        } else if (s == GIstates.AggSeedLocked) {
            _drawCombining(m, gi);
        } else if (s == GIstates.T1nT2Bcreated) {
            _sealResultTooEarly(x, gi, 0, r);
            _open(m, abi.encodeCall(x.tc.startT1Aggregation, (gi)));
        } else if (s == GIstates.T1AggregationStarted) {
            if (_combineAll(m, gi, seed, false, false)) _open(m, abi.encodeCall(x.tc.startT1AggregationReveal, (gi)));
        } else if (s == GIstates.T1AggregationRevealStarted) {
            if (_combineAll(m, gi, seed, false, true)) _closeCombining(m, gi, false);
        } else if (s == GIstates.T1AggregationDone) {
            if (r.hasT2) _sealResultTooEarly(x, gi, T2, r);
            _open(m, abi.encodeCall(x.tc.startT2Aggregation, (gi)));
        } else if (s == GIstates.T2AggregationStarted) {
            if (_combineAll(m, gi, seed, true, false)) _open(m, abi.encodeCall(x.tc.startT2AggregationReveal, (gi)));
        } else if (s == GIstates.T2AggregationRevealStarted) {
            if (_combineAll(m, gi, seed, true, true)) _closeCombining(m, gi, true);
        } else if (s == GIstates.T2AggregationDone) {
            _penalizeAuditors(m, gi, r);
        } else if (s == GIstates.AuditorsSlashed) {
            _penalizeAggregators(m, gi, r);
        } else if (s == GIstates.AggregatorsSlashed) {
            _settle(m, gi, r);
        } else {
            fail("R5: the round is in a state nobody expected");
        }
    }

    /// @dev The owner opens or closes a phase, and it has to work.
    function _open(uint256 m, bytes memory data) internal {
        _must(models[m].owner, address(models[m].tc), data, "R5: the owner could not move the round on");
        models[m].tries = 0;
    }

    /// @dev A round that can't go on, for a reason already on the team's list.
    function _stuck(uint256 m, string memory why) internal {
        models[m].stuck = true;
        _note(why);
        _note("round stuck for a known reason");
        for (uint256 i = 0; i < live.length; i++) {
            if (live[i] == m) {
                live[i] = live[live.length - 1];
                live.pop();
                break;
            }
        }
        if (models.length < MAX_MODELS) _launch();
    }

    // ── 1. Paying for a round and starting it ────────────────────────────────

    function _begin(uint256 m, uint256 gi, uint256 seed) internal {
        Model storage x = models[m];
        uint256 next = gi + 1;
        Round storage r = rounds[m][next];
        bytes memory start = abi.encodeWithSignature("startGI(uint256)", next);

        if (x.disabled) {
            _mustFail(x.owner, address(x.tc), start, TA_ModelDisabled.selector, "R10: a stopped model started a round");
            _mustFail(
                outsider,
                address(emission),
                abi.encodeCall(emission.fundGI, (next, address(x.ta))),
                DinEmission.ModelDisabledForEmission.selector,
                "R12: a stopped model was given issuance"
            );
            if (_pick(seed, "enable", 2) == 0) {
                vm.prank(rep);
                registry.enableModel(m);
                x.disabled = false;
            }
            return;
        }
        if (r.pool == 0) {
            if (_pick(seed, "unfunded", 3) == 0) {
                _mustFail(
                    x.owner, address(x.tc), start, TC_GIRewardPoolNotFunded.selector, "R10: an unpaid round started"
                );
            }
            if (_pick(seed, "issuance", 3) != 0) _issue(m, next);
            if (r.pool == 0 || _pick(seed, "topup", 2) == 0) _payIn(m, next, 1 ether + _roll(seed, "fee") % 500 ether);
        }

        r.wantAggregators = _pick(seed, "few", 12) == 0 ? 3 + _pick(seed, "a", 3) : 9 + _pick(seed, "a", 4);
        r.wantAuditors = _pick(seed, "u2", 7) == 0 ? 3 + _pick(seed, "u", 3) : 6 + _pick(seed, "u", 4);
        r.wantClients = _pick(seed, "quiet", 16) == 0 ? _pick(seed, "c", 3) : 5 + _pick(seed, "c", 4);

        if (_pick(seed, "newmark", 4) == 0) {
            x.passMark = 40 + _pick(seed, "mark", 21);
            start = abi.encodeWithSignature("startGI(uint256,uint256)", next, x.passMark);
        }
        _open(m, start);
        assertEq(x.tc.GI(), next, "R5: rounds are numbered one after another");
        _note("rounds started");
    }

    function _payIn(uint256 m, uint256 gi, uint256 amount) internal {
        Model storage x = models[m];
        if (token.balanceOf(x.owner) < amount) {
            minted += _buy(x.owner, 0.01 ether);
            ethIn += 0.01 ether;
        }
        _must(x.owner, address(x.ta), abi.encodeCall(x.ta.depositRewards, (gi, amount)), "R1: a payment was refused");
        x.auditorHolds += amount;
        rounds[m][gi].pool += amount;
    }

    /// @dev Anyone may trigger issuance for a round. The amount follows the
    ///      published schedule and nothing else.
    function _issue(uint256 m, uint256 gi) internal {
        Model storage x = models[m];
        bytes memory data = abi.encodeCall(emission.fundGI, (gi, address(x.ta)));
        if (issuedFor[m][gi]) {
            _mustFail(outsider, address(emission), data, DinEmission.GIAlreadyFunded.selector, "R12: issued twice");
            return;
        }
        uint256 epoch = roundsFunded[m] / EMISSION_EPOCH_LENGTH;
        if (epoch >= EMISSION_MAX_EPOCHS) {
            _mustFail(
                outsider, address(emission), data, DinEmission.EmissionExhausted.selector, "R12: issued past the end"
            );
            _note("issuance finished");
            return;
        }
        uint256 amount = EMISSION_PER_GI;
        for (uint256 i = 0; i < epoch; i++) amount = (amount * EMISSION_DECAY_BPS) / 10_000;
        _must(outsider, address(emission), data, "R12: issuance that was due was refused");
        issuedFor[m][gi] = true;
        roundsFunded[m]++;
        if (epoch == EMISSION_MAX_EPOCHS - 1) _note("issuance in its last period");
        issued += amount;
        minted += amount;
        x.auditorHolds += amount;
        rounds[m][gi].pool += amount;
        _note("issuance");
    }

    // ── 2. Validators sign up ────────────────────────────────────────────────

    /// @dev Some validators sign up, in random order. Returns true once enough
    ///      have, or nobody else can.
    function _joinAll(uint256 m, uint256 gi, uint256 seed, bool combining) internal returns (bool) {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        address target = combining ? address(x.tc) : address(x.ta);
        address[] storage list = combining ? r.aggregators : r.auditors;
        uint256 want = combining ? r.wantAggregators : r.wantAuditors;
        uint256 start = _pick(seed, "from", VALIDATORS);
        uint256 joined;
        for (uint256 i = 0; i < VALIDATORS && list.length < want; i++) {
            address v = validators[(start + i * 7) % VALIDATORS];
            bytes memory data = combining
                ? abi.encodeCall(x.tc.registerDINaggregator, (gi))
                : abi.encodeCall(x.ta.registerDINAuditor, (gi));
            if (_in(v, list)) {
                if (!_canWork(v)) continue;
                _mustFail(
                    v,
                    target,
                    data,
                    combining ? TC_AggregatorAlreadyRegistered.selector : TA_AuditorAlreadyRegistered.selector,
                    "R9: one person joined twice"
                );
                continue;
            }
            if (_in(v, r.aggregators)) {
                if (!combining && i < 2) {
                    _mustFail(v, target, data, TA_DualRoleNotAllowed.selector, "R9: one person took both jobs");
                }
                continue;
            }
            (bytes4 no) = _whyNotJoin(m, v, combining);
            if (no != bytes4(0)) {
                if (i < 4) _mustFail(v, target, data, no, "R9: someone without the stake got in");
                continue;
            }
            // Later turns are certain, so that sign-up always comes to an end.
            if (x.tries < 2 && _roll(seed, vm.toString(i)) % 4 == 0) continue;
            _must(v, target, data, "R9: a staked validator was turned away");
            list.push(v);
            places[v]++;
            joined++;
        }
        x.tries++;
        return list.length >= want || (joined == 0 && x.tries > 2);
    }

    function _whyNotJoin(uint256 m, address v, bool combining) internal view returns (bytes4) {
        if (!_canWork(v)) return combining ? TC_AggregatorNotActive.selector : TA_AuditorNotActive.selector;
        uint256 active = staked[v];
        if (m == 1 && active < floorOfSecondModel) {
            return combining ? TC_StakeBelowModelFloor.selector : TA_StakeBelowModelFloor.selector;
        }
        if (placesPerStake > 0 && places[v] >= (active / MIN_STAKE) * placesPerStake) {
            return
                combining
                    ? TC_ConcurrentRegistrationCapReached.selector
                    : TA_ConcurrentRegistrationCapReached.selector;
        }
        return bytes4(0);
    }

    // ── 3. People with data send their updates ───────────────────────────────

    function _submitAll(uint256 m, uint256 gi, uint256 seed) internal returns (bool) {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        uint256 now_ = 1 + _pick(seed, "howmany", 4);
        for (uint256 i = 0; i < now_ && r.clients.length < r.wantClients; i++) {
            address c = clients[r.clients.length];
            uint256 index = r.clients.length;
            bytes memory data = abi.encodeCall(x.ta.submitLocalModel, (keccak256(abi.encode(m, gi, c)), gi));
            // They have staked nothing. They may own INZ only from being paid here.
            if (gi == 1) assertEq(token.balanceOf(c) + stake.slashableStakeOf(c), _paidBefore(c), "R11: a data holder needed INZ");
            _must(c, address(x.ta), data, "R11: a data holder was turned away");
            r.clients.push(c);
            _mustFail(c, address(x.ta), data, TA_AlreadySubmitted.selector, "R11: two updates from one address");
            (address by, bytes32 file, uint40 at,,,,) = x.ta.lmSubmissions(gi, index);
            assertEq(file, keccak256(abi.encode(m, gi, c)), "R11: another file was recorded for an update");
            assertEq(by, c, "R11: the update is recorded under another name");
            assertEq(at, vm.getBlockTimestamp(), "R11: wrong time on an update");
            uint256 q = _roll(seed, vm.toString(index)) % 100;
            r.truth.push(q < 80 ? 75 + q % 20 : q < 92 ? 45 + q % 18 : 5 + q % 20);
        }
        return r.clients.length >= r.wantClients;
    }

    // ── 4. The random draws ──────────────────────────────────────────────────

    function _lockSeed(uint256 m, uint256 gi, uint256 seed, bool audit) internal {
        Model storage x = models[m];
        bytes memory data = audit ? abi.encodeCall(x.tc.lockAuditSeed, (gi)) : abi.encodeCall(x.tc.lockAggSeed, (gi));
        uint256 due = audit ? x.tc.auditSeedBlock(gi) : x.tc.aggSeedBlock(gi);
        assertEq(due, x.drawBlock, "R9: the draw hangs on another block than the one announced");
        if (vm.getBlockNumber() <= due) {
            _mustFail(
                outsider,
                address(x.tc),
                data,
                audit ? TC_AuditSeedBlockNotMined.selector : TC_AggSeedBlockNotMined.selector,
                "R9: a draw was fixed before its block existed"
            );
            vm.roll(due + 1 + _pick(seed, "wait", 40));
            if (_pick(seed, "late", 10) == 0) vm.roll(due + 300);
        }
        bool tooLate = vm.getBlockNumber() > due + 256;
        _must(outsider, address(x.tc), data, "R5: nobody could fix the draw");
        GIstates s = x.tc.GIstate();
        if (tooLate) {
            assertTrue(s == GIstates.LMSclosed || s == GIstates.LMSevaluationClosed, "R9: an old block was used");
            _note("draw moved to a later block");
            x.drawBlock = vm.getBlockNumber() + 7;
        } else {
            assertTrue(s == GIstates.AuditSeedLocked || s == GIstates.AggSeedLocked, "R5: the draw was not fixed");
            assertEq(
                audit ? x.tc.auditSeed(gi) : x.tc.aggSeed(gi),
                keccak256(abi.encodePacked(blockhash(due), gi, audit ? "AUD" : "AGG")),
                "R9: the draw does not come from the announced block"
            );
            _drawStaysFixed(m, gi);
        }
    }

    /// @dev Once a draw is fixed, nobody can draw again or send the round back.
    function _drawStaysFixed(uint256 m, uint256 gi) internal {
        DINTaskCoordinator tc = models[m].tc;
        string memory why = "R9: a draw was made twice";
        if (tc.auditSeed(gi) != 0) {
            _mustFail(
                outsider, address(tc), abi.encodeCall(tc.lockAuditSeed, (gi)), TC_AuditSeedAlreadyLocked.selector, why
            );
        }
        if (tc.aggSeed(gi) != 0) {
            _mustFail(
                outsider, address(tc), abi.encodeCall(tc.lockAggSeed, (gi)), TC_AggSeedAlreadyLocked.selector, why
            );
        }
    }

    function _countWorking(address[] storage list) internal view returns (uint256 n) {
        for (uint256 i = 0; i < list.length; i++) {
            if (_canWork(list[i])) n++;
        }
    }

    function _batchesFor(uint256 updates) internal pure returns (uint256) {
        return updates / 3 + (updates % 3 == 2 ? 1 : 0);
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }

    function _drawAudit(uint256 m, uint256 gi) internal {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        bytes memory data = abi.encodeCall(x.tc.createAuditorsBatches, (gi));
        uint256 working = _countWorking(r.auditors);
        if (r.auditors.length < 3) {
            _mustFail(x.owner, address(x.tc), data, TA_NotEnoughAuditors.selector, "R9: a batch without auditors");
            return _stuck(m, "stuck: too few auditors (#222)");
        }
        if (r.clients.length == 0) {
            vm.prank(x.owner);
            (bool ok, bytes memory ret) = address(x.tc).call(data);
            // Today this is a plain arithmetic underflow in the shuffle.
            assertTrue(
                !ok && keccak256(ret) == keccak256(abi.encodeWithSignature("Panic(uint256)", 0x11)),
                "R5: known problem #440 behaves differently: a fix, or a new bug?"
            );
            return _stuck(m, "stuck: no update came in (#440)");
        }
        if (working < 3) {
            _mustFail(x.owner, address(x.tc), data, TA_NotEnoughAuditors.selector, "R9: a batch without auditors");
            // Those who joined may top up their stake and come back; wait a while for them.
            if (++x.tries > 12) _stuck(m, "stuck: too few auditors (#222)");
            return;
        }
        _open(m, data);

        uint256 n = _min(_batchesFor(r.clients.length), working / 3);
        assertEq(x.ta.AuditorsBatchCount(gi), n, "R9: wrong number of audit batches");
        r.auditBatches = n;
        uint256 seated;
        bool[] memory used = new bool[](r.clients.length);
        uint256[] memory drawn = new uint256[](r.clients.length);
        for (uint256 i = 0; i < drawn.length; i++) drawn[i] = i;
        drawn = _shuffledUpdates(drawn, x.tc.auditSeed(gi), "AUD_IDX");
        for (uint256 b = 0; b < n; b++) {
            (, address[] memory who, uint256[] memory idx,) = x.ta.getAuditorsBatch(gi, b);
            assertEq(who.length, 3, "R9: an audit batch needs three auditors");
            for (uint256 i = 0; i < who.length; i++) {
                assertTrue(_in(who[i], r.auditors), "R9: a stranger got an auditor's seat");
                assertTrue(_canWork(who[i]), "R9: a seat went to someone who can't work");
                for (uint256 c = 0; c <= b; c++) {
                    assertFalse(_in(who[i], r.auditSeats[c]), "R9: one auditor, two seats");
                }
                r.auditSeats[b].push(who[i]);
            }
            assertTrue(idx.length == 2 || idx.length == 3, "R9: wrong batch size");
            for (uint256 i = 0; i < idx.length; i++) {
                assertFalse(used[idx[i]], "R9: an update was sent to two batches");
                assertEq(idx[i], drawn[3 * b + i], "R9: the updates to score don't follow the draw");
                used[idx[i]] = true;
            }
            r.auditUpdates[b] = idx;
            seated += idx.length;
        }
        if (working == r.auditors.length) {
            address[] memory order =
                _shuffled(r.auditors, keccak256(abi.encodePacked(x.tc.auditSeed(gi), "AUD_ADDR")));
            for (uint256 i = 0; i < 3 * n; i++) {
                assertEq(r.auditSeats[i / 3][i % 3], order[i], "R9: the auditors' seats don't follow the draw");
            }
        }
        // Every update that fits is scored. One left over, or more when too few
        // auditors came, is never looked at.
        uint256 left = r.clients.length;
        assertEq(seated, _fits(left, n), "R9: updates were left out that had a place");
        if (seated < left) _note("updates never scored: no batch for them (#466)");
    }

    /// @dev The published shuffle: from the end down, swap with a place chosen by
    ///      the draw. When nobody has left, seats are handed out in this order.
    function _shuffled(address[] storage from, bytes32 s) internal view returns (address[] memory list) {
        list = from;
        for (uint256 i = list.length - 1; i > 0; i--) {
            uint256 j = uint256(keccak256(abi.encodePacked(s, i, list.length))) % (i + 1);
            (list[i], list[j]) = (list[j], list[i]);
        }
    }

    /// @dev The same shuffle for the updates, which always follow the draw.
    function _shuffledUpdates(uint256[] memory list, bytes32 seed, string memory tag)
        internal
        pure
        returns (uint256[] memory)
    {
        bytes32 s = keccak256(abi.encodePacked(seed, tag));
        for (uint256 i = list.length - 1; i > 0; i--) {
            uint256 j = uint256(keccak256(abi.encodePacked(s, i, list.length))) % (i + 1);
            (list[i], list[j]) = (list[j], list[i]);
        }
        return list;
    }

    /// @dev The accepted updates, in the order they came in, then shuffled.
    function _drawnToCombine(uint256 m, uint256 gi) internal view returns (uint256[] memory list) {
        Round storage r = rounds[m][gi];
        list = new uint256[](r.approved.length);
        uint256 n;
        for (uint256 u = 0; u < r.clients.length; u++) {
            if (_contains(r.approved, u)) list[n++] = u;
        }
        return _shuffledUpdates(list, models[m].tc.aggSeed(gi), "AGG_IDX");
    }

    /// @dev How many of these updates have a place in n batches of three.
    function _fits(uint256 updates, uint256 n) internal pure returns (uint256) {
        return n < _batchesFor(updates) ? 3 * n : updates - (updates % 3 == 1 ? 1 : 0);
    }

    function _handOutTestData(uint256 m, uint256 gi, uint256 seed) internal {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        bytes memory done = abi.encodeCall(x.tc.setTestDataAssignedFlag, (gi, true));
        if (r.auditBatches > 0 && _pick(seed, "early", 3) == 0) {
            _mustFail(
                x.owner, address(x.tc), done, TA_TestDataNotAssigned.selector, "R10: scoring opened without test data"
            );
        }
        for (uint256 b = 0; b < r.auditBatches; b++) {
            _must(
                x.owner,
                address(x.ta),
                abi.encodeCall(
                    x.ta.assignAuditTestDataset, (gi, b, hex"c1d0", _wrappedKeys(), _commitment(m, gi, b, 0))
                ),
                "R5: the owner could not hand out test data"
            );
            _checkTestData(m, gi, b, 0);
            if (b + 1 < r.auditBatches) {
                _mustFail(
                    x.owner, address(x.tc), done, TA_TestDataNotAssigned.selector, "R10: scoring opened without test data"
                );
            }
        }
        _open(m, done);
    }

    /// @dev Each auditor of the batch gets their own key, and the promise about
    ///      the data is the newest one.
    function _checkTestData(uint256 m, uint256 gi, uint256 b, uint256 version) internal view {
        DINTaskAuditor ta = models[m].ta;
        for (uint256 i = 0; i < 3; i++) {
            address a = rounds[m][gi].auditSeats[b][i];
            assertEq(ta.encryptedTestDataKey(gi, b, a), abi.encode("wrapped", i), "R5: an auditor got the wrong key");
        }
        assertEq(ta.testDataCommitments(gi, b), _commitment(m, gi, b, version), "R5: an old promise about the data stands");
    }

    function _wrappedKeys() internal pure returns (bytes[] memory keys) {
        keys = new bytes[](3);
        for (uint256 i = 0; i < 3; i++) keys[i] = abi.encode("wrapped", i);
    }

    function _dataKey(uint256 m, uint256 gi, uint256 b, uint256 version) internal pure returns (bytes memory) {
        return abi.encode("key", m, gi, b, version);
    }

    function _commitment(uint256 m, uint256 gi, uint256 b, uint256 version) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(gi, b, keccak256(_dataKey(m, gi, b, version)), keccak256("test data")));
    }

    // ── 5. Scoring: seal, then open ──────────────────────────────────────────

    /// @dev What this auditor will say about this update.
    function _opinion(uint256 m, uint256 gi, address a, uint256 u) internal view returns (uint256 score, bool vote) {
        uint256 q = rounds[m][gi].truth[u];
        score = q + uint256(_k(a, u)) % 4;
        vote = q >= 50;
        if (_persona(m, gi, a) == Persona.Cheats) {
            score = vote ? 0 : 100;
            vote = !vote;
        }
    }

    function _scoreAll(uint256 m, uint256 gi, uint256 seed, bool opening) internal returns (bool allDone) {
        Round storage r = rounds[m][gi];
        allDone = true;
        uint256 n = r.auditBatches * 3;
        if (n == 0) return true;
        uint256 start = _pick(seed, "from", n);
        for (uint256 i = 0; i < n; i++) {
            uint256 seat = (start + i) % n;
            uint256 b = seat / 3;
            address a = r.auditSeats[b][seat % 3];
            Persona p = _persona(m, gi, a);
            if (opening) _sealScoreTooLate(m, gi, b, a);
            if (p == Persona.Missing) continue;
            if (opening && p == Persona.Copycat) {
                _copyScore(m, gi, b, seat % 3);
                continue;
            }
            for (uint256 j = 0; j < r.auditUpdates[b].length; j++) {
                uint256 u = r.auditUpdates[b][j];
                if (p == Persona.Sloppy && j == 0) continue;
                bytes32 k = _k(a, u);
                if ((opening ? r.openScore[k] : r.sealedScore[k]) != 0) continue;
                if (opening && r.sealedScore[k] == 0) continue;
                if (_roll(seed, vm.toString(seat)) % 4 == 0 && models[m].tries < 3) {
                    allDone = false;
                    break;
                }
                _score(m, gi, b, u, a, opening, _roll(seed, "probe") % 5 == 0);
            }
        }
        models[m].tries++;
        if (allDone) models[m].tries = 0;
    }

    function _neighbor(address[] storage seats, address a) internal view returns (address) {
        return seats[0] == a ? seats[1] : seats[1] == a ? seats[2] : seats[0];
    }

    /// @dev The copycat sealed a copy of the neighbor's seal, and now tries to
    ///      pass the neighbor's answer off as their own. The seal carries the neighbor's name, so it can't open.
    function _copyScore(uint256 m, uint256 gi, uint256 b, uint256 seat) internal {
        Round storage r = rounds[m][gi];
        address a = r.auditSeats[b][seat];
        address peer = _neighbor(r.auditSeats[b], a);
        uint256 u = r.auditUpdates[b][0];
        if (r.sealedScore[_k(a, u)] == 0 || !_canWork(a)) return;
        (uint256 score, bool vote) = _opinion(m, gi, peer, u);
        _mustFail(
            a,
            address(models[m].ta),
            abi.encodeCall(models[m].ta.revealAuditScore, (gi, b, u, score, vote, _salt(peer))),
            TA_RevealHashMismatch.selector,
            "R10: a copied score was accepted"
        );
        _note("copied answer refused");
    }

    /// @dev Once answers are being opened, nobody may still seal one.
    function _sealScoreTooLate(uint256 m, uint256 gi, uint256 b, address a) internal {
        uint256 u = rounds[m][gi].auditUpdates[b][0];
        if (rounds[m][gi].sealedScore[_k(a, u)] != 0) return;
        _mustFail(
            a,
            address(models[m].ta),
            abi.encodeCall(models[m].ta.commitAuditScore, (gi, b, u, keccak256("late"))),
            TA_CommitPhaseNotOpen.selector,
            "R10: a score was sealed after others were opened"
        );
        _note("late seal refused");
    }

    function _score(uint256 m, uint256 gi, uint256 b, uint256 u, address a, bool opening, bool probe) internal {
        Round storage r = rounds[m][gi];
        DINTaskAuditor ta = models[m].ta;
        (uint256 score, bool vote) = _opinion(m, gi, a, u);
        bytes32 k = _k(a, u);
        bytes32 seal = _sealScore(score, vote, a, gi, b, u);
        if (_persona(m, gi, a) == Persona.Copycat) {
            address peer = _neighbor(r.auditSeats[b], a);
            (uint256 s, bool v) = _opinion(m, gi, peer, u);
            seal = _sealScore(s, v, peer, gi, b, u);
        }
        bytes memory data = opening
            ? abi.encodeCall(ta.revealAuditScore, (gi, b, u, score, vote, _salt(a)))
            : abi.encodeCall(ta.commitAuditScore, (gi, b, u, seal));
        if (opening && probe && _canWork(a)) {
            _mustFail(
                a,
                address(ta),
                abi.encodeCall(ta.revealAuditScore, (gi, b, u, 101, vote, _salt(a))),
                TA_ScoreOutOfRange.selector,
                "R6: a score above 100"
            );
        }
        if (!_canWork(a)) {
            _mustFail(a, address(ta), data, TA_AuditorNotActive.selector, "R10: someone without live stake scored");
            _note("could not work: stake gone or jailed");
            blocked[keccak256(abi.encode(m, gi, a))] = true;
            return;
        }
        if (probe && opening) {
            _mustFail(
                a,
                address(ta),
                abi.encodeCall(ta.revealAuditScore, (gi, b, u, (score + 1) % 101, vote, _salt(a))),
                TA_RevealHashMismatch.selector,
                "R10: an answer was changed after sealing"
            );
        }
        _must(a, address(ta), data, "R5: an auditor could not do the job");
        uint256 packed = (score << 1 | (vote ? 1 : 0)) + 1;
        if (opening) {
            r.openScore[k] = packed;
            r.scoresGiven[a]++;
            r.totalScoresGiven++;
            if (probe) _mustFail(a, address(ta), data, TA_AlreadyVoted.selector, "R10: scored twice");
        } else {
            r.sealedScore[k] = packed;
            if (probe) {
                _mustFail(
                    a,
                    address(ta),
                    abi.encodeCall(ta.revealAuditScore, (gi, b, u, score, vote, _salt(a))),
                    TA_RevealPhaseNotOpen.selector,
                    "R10: a score was opened while others were sealing"
                );
            }
            if (probe) _mustFail(a, address(ta), data, TA_AlreadyCommitted.selector, "R10: sealed twice");
            if (probe && r.auditBatches > 1) {
                uint256 other = r.auditUpdates[(b + 1) % r.auditBatches][0];
                _mustFail(
                    a,
                    address(ta),
                    abi.encodeCall(ta.commitAuditScore, (gi, b, other, seal)),
                    TA_InvalidModelIndex.selector,
                    "R9: an auditor scored another batch's update"
                );
                _note("scoring another batch's update refused");
            }
        }
    }

    function _closeScoring(uint256 m, uint256 gi) internal {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        bytes memory data = abi.encodeCall(x.tc.closeLMsubmissionsEvaluation, (gi));
        uint256 scored;
        for (uint256 b = 0; b < r.auditBatches; b++) {
            for (uint256 j = 0; j < r.auditUpdates[b].length; j++) {
                if (_judge(m, gi, b, r.auditUpdates[b][j])) scored++;
            }
        }
        if (scored == 0) {
            _mustFail(
                x.owner,
                address(x.tc),
                data,
                TC_FailedToFinalizeEvaluation.selector,
                "R5: known problem #440 behaves differently: a fix, or a new bug?"
            );
            return _stuck(m, "stuck: no update was scored (#440)");
        }
        _open(m, data);
        x.drawBlock = vm.getBlockNumber() + 7;
        address late = r.auditSeats[0][0];
        _mustFail(
            late,
            address(x.ta),
            abi.encodeCall(x.ta.revealAuditScore, (gi, 0, r.auditUpdates[0][0], 50, true, _salt(late))),
            TA_RevealPhaseNotOpen.selector,
            "R10: a score was opened after its phase"
        );
        for (uint256 u = 0; u < r.clients.length; u++) {
            (,,,, bool evaluated,, uint256 median) = _submission(x.ta, gi, u);
            assertEq(median, r.median[u], "R6: the score is not the middle one");
            assertEq(evaluated, r.judged[u], "R6: scored with too few answers, or not scored");
        }
        uint256[] memory got = x.ta.approvedModelIndexes(gi);
        assertEq(got.length, r.approved.length, "R6: the list of accepted updates is wrong");
        for (uint256 i = 0; i < got.length; i++) {
            (,,, bool eligible, bool evaluated, bool approved, uint256 median) = _submission(x.ta, gi, got[i]);
            assertTrue(eligible && evaluated && approved, "R6: an update got in without passing");
            assertTrue(_contains(r.approved, got[i]), "R6: an update got in that should not have");
            assertEq(median, r.median[got[i]], "R6: the score is not the middle one");
        }
    }

    /// @dev What this person has been paid by the models so far, in the books.
    function _paidBefore(address who) internal view returns (uint256) {
        return cashedOut[who];
    }

    function _submission(DINTaskAuditor ta, uint256 gi, uint256 i)
        internal
        view
        returns (address, bytes32, uint40, bool, bool, bool, uint256)
    {
        return ta.lmSubmissions(gi, i);
    }

    function _contains(uint256[] storage list, uint256 value) internal view returns (bool) {
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == value) return true;
        }
        return false;
    }

    /// @dev Works out the score and the decision from the answers themselves.
    ///      Returns true if at least two auditors answered.
    function _judge(uint256 m, uint256 gi, uint256 b, uint256 u) internal returns (bool) {
        Round storage r = rounds[m][gi];
        uint256[3] memory s;
        uint256 n;
        uint256 yes;
        uint256 honest;
        for (uint256 i = 0; i < 3; i++) {
            address a = r.auditSeats[b][i];
            uint256 packed = r.openScore[_k(a, u)];
            if (packed == 0) continue;
            s[n++] = (packed - 1) >> 1;
            if ((packed - 1) & 1 == 1) yes++;
            if (_persona(m, gi, a) != Persona.Cheats) honest++;
        }
        if (n < 2) return false;
        uint256 median;
        if (n == 2) {
            median = (s[0] + s[1]) / 2;
        } else {
            uint256 hi = s[0] > s[1] ? s[0] : s[1];
            uint256 lo = s[0] > s[1] ? s[1] : s[0];
            median = s[2] >= hi ? hi : s[2] <= lo ? lo : s[2];
        }
        r.median[u] = median;
        r.judged[u] = true;
        if (yes >= 2 && median < models[m].passMark) _note("liked by most, but below the pass mark");
        if (yes >= 2 && median >= models[m].passMark) {
            r.approved.push(u);
            r.totalApprovedScore += median;
        }
        if (honest * 2 > n) {
            // Fewer than half cheated, so the middle score must stay close to the
            // truth. (The contract's score is compared with this one afterwards.)
            assertTrue(median >= r.truth[u] && median <= r.truth[u] + 3, "R6: a minority moved a score");
            _note("honest majority scored an update");
        }
        return true;
    }

    // ── 6. Combining: draw, seal, open ───────────────────────────────────────

    function _drawCombining(uint256 m, uint256 gi) internal {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        bytes memory data = abi.encodeCall(x.tc.autoCreateTier1AndTier2, (gi));
        uint256 working = _countWorking(r.aggregators);
        uint256 joined = r.aggregators.length;
        if (joined < 3) {
            _mustFail(x.owner, address(x.tc), data, TC_NotEnoughValidators.selector, "R9: a batch without aggregators");
            return _stuck(m, "stuck: too few aggregators (#222)");
        }
        if (r.approved.length < 3) {
            _mustFail(
                x.owner,
                address(x.tc),
                data,
                TC_NotEnoughApprovedModels.selector,
                "R5: known problem #440 behaves differently: a fix, or a new bug?"
            );
            return _stuck(m, "stuck: fewer than three accepted (#440)");
        }
        if (working < 3) {
            _mustFail(x.owner, address(x.tc), data, TC_NotEnoughValidators.selector, "R9: a batch without aggregators");
            if (++x.tries > 12) _stuck(m, "stuck: too few aggregators (#222)");
            return;
        }
        _open(m, data);

        uint256 need = _batchesFor(r.approved.length);
        uint256 n = x.tc.tier1BatchCount(gi);
        assertEq(n, _min(_min(need, joined / 3), working / 3), "R9: wrong number of T1 batches");
        r.t1Batches = n;
        uint256 combined;
        uint256[] memory drawn = _drawnToCombine(m, gi);
        for (uint256 b = 0; b < n; b++) {
            (, address[] memory who, uint256[] memory idx,,) = x.tc.getTier1Batch(gi, b);
            _seat(r, b, who);
            combined += idx.length;
            assertTrue(idx.length == 2 || idx.length == 3, "R9: wrong T1 batch size");
            for (uint256 i = 0; i < idx.length; i++) {
                assertTrue(_contains(r.approved, idx[i]), "R6: an update that failed was combined");
                assertEq(idx[i], drawn[3 * b + i], "R9: the updates to combine don't follow the draw");
                for (uint256 c = 0; c <= b; c++) {
                    uint256[] memory other;
                    if (c < b) (,, other,,) = x.tc.getTier1Batch(gi, c);
                    else other = idx;
                    for (uint256 j = 0; j < other.length; j++) {
                        if (c == b && j == i) continue;
                        assertTrue(other[j] != idx[i], "R9: an update was counted twice");
                    }
                }
            }
            r.truthResult[b] = keccak256(abi.encode("combined", m, gi, b, idx));
        }
        (bool ok, bytes memory ret) = address(x.tc).staticcall(abi.encodeCall(x.tc.getTier2Batch, (gi, 0)));
        r.hasT2 = ok;
        // The final batch gets three of the people left over once every T1 batch
        // the round could need has its seats, if enough people are still here.
        uint256 reserved = _min(need, joined / 3);
        bool due = joined - 3 * reserved >= 3 && working >= 3 * (n + 1);
        assertEq(ok, due, "R5: the final batch is missing, or there without people for it");
        if (ok) {
            (, address[] memory who,,) = abi.decode(ret, (uint256, address[], bool, bytes32));
            _seat(r, T2, who);
        } else {
            _note("no final batch: too few aggregators (#431)");
        }
        if (working == joined) {
            address[] memory order =
                _shuffled(r.aggregators, keccak256(abi.encodePacked(x.tc.aggSeed(gi), "AGG_ADDR")));
            for (uint256 i = 0; i < 3 * n; i++) {
                assertEq(r.seats[i / 3][i % 3], order[i], "R9: the aggregators' seats don't follow the draw");
            }
            for (uint256 i = 0; ok && i < 3; i++) {
                assertEq(r.seats[T2][i], order[3 * reserved + i], "R9: the final batch doesn't follow the draw");
            }
        }
        assertEq(combined, _fits(r.approved.length, n), "R9: accepted updates were left out that had a place");
        if (combined < r.approved.length) _note("accepted updates left out: no batch for them (#432)");
    }

    function _seat(Round storage r, uint256 group, address[] memory who) internal {
        assertEq(who.length, 3, "R9: a combining batch needs three aggregators");
        for (uint256 i = 0; i < 3; i++) {
            assertTrue(_in(who[i], r.aggregators), "R9: a stranger got an aggregator's seat");
            assertTrue(_canWork(who[i]), "R9: a seat went to someone who can't work");
            assertFalse(_in(who[i], r.seats[T2]), "R9: one aggregator, two seats");
            for (uint256 b = 0; b < r.t1Batches; b++) {
                assertFalse(_in(who[i], r.seats[b]), "R9: one aggregator, two seats");
            }
            r.seats[group].push(who[i]);
        }
    }

    function _groups(Round storage r, bool tier2) internal view returns (uint256) {
        return tier2 ? (r.hasT2 ? 1 : 0) : r.t1Batches;
    }

    function _combineAll(uint256 m, uint256 gi, uint256 seed, bool tier2, bool opening)
        internal
        returns (bool allDone)
    {
        Round storage r = rounds[m][gi];
        allDone = true;
        uint256 n = _groups(r, tier2) * 3;
        if (n == 0) return true;
        if (tier2) {
            bytes32 all;
            for (uint256 b = 0; b < r.t1Batches; b++) all = keccak256(abi.encode(all, r.accepted[b]));
            r.truthResult[T2] = keccak256(abi.encode("global model", m, gi, all));
        }
        uint256 start = _pick(seed, "from", n);
        for (uint256 i = 0; i < n; i++) {
            uint256 seat = (start + i) % n;
            uint256 group = tier2 ? T2 : seat / 3;
            address a = r.seats[group][seat % 3];
            Persona p = _persona(m, gi, a);
            if (opening) _sealResultTooLate(m, gi, group, a);
            if (p == Persona.Missing) continue;
            if (opening && p == Persona.Copycat) {
                _copyResult(m, gi, group, a);
                continue;
            }
            bytes32 k = _k(a, group);
            if ((opening ? r.openResult[k] : r.sealedResult[k]) != 0) continue;
            if (opening && r.sealedResult[k] == 0) continue;
            if (_roll(seed, vm.toString(seat)) % 4 == 0 && models[m].tries < 3) {
                allDone = false;
                continue;
            }
            _combine(m, gi, group, a, opening, _roll(seed, "probe") % 4 == 0);
        }
        models[m].tries++;
        if (allDone) models[m].tries = 0;
    }

    /// @dev Cheats in the same round sometimes agree on the same false file.
    function _resultOf(uint256 m, uint256 gi, uint256 group, address a) internal view returns (bytes32) {
        if (_persona(m, gi, a) != Persona.Cheats) return rounds[m][gi].truthResult[group];
        bool together = uint256(keccak256(abi.encode(runSalt, m, gi, group, "together"))) % 2 == 0;
        return keccak256(abi.encode("false", m, gi, group, together ? address(0) : a));
    }

    function _sealResultTooEarly(Model storage x, uint256 gi, uint256 group, Round storage r) internal {
        _mustFail(
            r.seats[group][0],
            address(x.tc),
            group == T2
                ? abi.encodeCall(x.tc.commitT2Aggregation, (gi, 0, keccak256("early")))
                : abi.encodeCall(x.tc.commitT1Aggregation, (gi, group, keccak256("early"))),
            group == T2 ? TC_T2AggregationNotStarted.selector : TC_T1AggregationNotStarted.selector,
            "R10: a result was sealed before its phase"
        );
    }

    function _sealResultTooLate(uint256 m, uint256 gi, uint256 group, address a) internal {
        if (rounds[m][gi].sealedResult[_k(a, group)] != 0) return;
        DINTaskCoordinator tc = models[m].tc;
        _mustFail(
            a,
            address(tc),
            group == T2
                ? abi.encodeCall(tc.commitT2Aggregation, (gi, 0, keccak256("late")))
                : abi.encodeCall(tc.commitT1Aggregation, (gi, group, keccak256("late"))),
            group == T2 ? TC_T2AggregationNotStarted.selector : TC_T1AggregationNotStarted.selector,
            "R10: a result was sealed after others were opened"
        );
        _note("late seal refused");
    }

    function _copyResult(uint256 m, uint256 gi, uint256 group, address a) internal {
        DINTaskCoordinator tc = models[m].tc;
        if (rounds[m][gi].sealedResult[_k(a, group)] == 0 || !_canWork(a)) return;
        address peer = _neighbor(rounds[m][gi].seats[group], a);
        bytes32 result = _resultOf(m, gi, group, peer);
        _mustFail(
            a,
            address(tc),
            group == T2
                ? abi.encodeCall(tc.revealT2Aggregation, (gi, 0, result, _salt(peer)))
                : abi.encodeCall(tc.revealT1Aggregation, (gi, group, result, _salt(peer))),
            group == T2 ? TC_T2RevealHashMismatch.selector : TC_T1RevealHashMismatch.selector,
            "R10: a copied result was accepted"
        );
        _note("copied answer refused");
    }

    function _combine(uint256 m, uint256 gi, uint256 group, address a, bool opening, bool probe) internal {
        Round storage r = rounds[m][gi];
        DINTaskCoordinator tc = models[m].tc;
        bytes32 result = _resultOf(m, gi, group, a);
        bytes memory data;
        bytes memory altered;
        address name = _persona(m, gi, a) == Persona.Copycat ? _neighbor(r.seats[group], a) : a;
        bytes32 seal = _sealResult(_resultOf(m, gi, group, name), name, gi, group == T2, group == T2 ? 0 : group);
        if (group == T2) {
            data = opening
                ? abi.encodeCall(tc.revealT2Aggregation, (gi, 0, result, _salt(a)))
                : abi.encodeCall(tc.commitT2Aggregation, (gi, 0, seal));
            altered = abi.encodeCall(tc.revealT2Aggregation, (gi, 0, keccak256("another"), _salt(a)));
        } else {
            data = opening
                ? abi.encodeCall(tc.revealT1Aggregation, (gi, group, result, _salt(a)))
                : abi.encodeCall(tc.commitT1Aggregation, (gi, group, seal));
            altered = abi.encodeCall(tc.revealT1Aggregation, (gi, group, keccak256("another"), _salt(a)));
        }
        if (!_canWork(a)) {
            _mustFail(a, address(tc), data, TC_AggregatorNotActive.selector, "R10: someone without live stake combined");
            _note("could not work: stake gone or jailed");
            blocked[keccak256(abi.encode(m, gi, a))] = true;
            return;
        }
        if (probe && opening) {
            _mustFail(
                a,
                address(tc),
                altered,
                group == T2 ? TC_T2RevealHashMismatch.selector : TC_T1RevealHashMismatch.selector,
                "R10: a result was changed after sealing"
            );
        }
        _must(a, address(tc), data, "R5: an aggregator could not do the job");
        if (opening) {
            r.openResult[_k(a, group)] = result;
            r.batchesDone[a]++;
            r.totalBatchesDone++;
            if (probe) _mustFail(a, address(tc), data, TC_AlreadySubmitted.selector, "R10: opened twice");
        } else {
            r.sealedResult[_k(a, group)] = seal;
            if (probe) {
                _mustFail(
                    a,
                    address(tc),
                    group == T2
                        ? abi.encodeCall(tc.revealT2Aggregation, (gi, 0, result, _salt(a)))
                        : abi.encodeCall(tc.revealT1Aggregation, (gi, group, result, _salt(a))),
                    group == T2 ? TC_T2RevealPhaseNotOpen.selector : TC_T1RevealPhaseNotOpen.selector,
                    "R10: a result was opened while others were sealing"
                );
                _mustFail(
                    a,
                    address(tc),
                    data,
                    group == T2 ? TC_T2AlreadyCommitted.selector : TC_T1AlreadyCommitted.selector,
                    "R10: sealed twice"
                );
            }
        }
    }

    function _closeCombining(uint256 m, uint256 gi, bool tier2) internal {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        bytes memory data = tier2
            ? abi.encodeCall(x.tc.finalizeT2Aggregation, (gi))
            : abi.encodeCall(x.tc.finalizeT1Aggregation, (gi));
        uint256 n = _groups(r, tier2);
        for (uint256 g = 0; g < n; g++) {
            uint256 group = tier2 ? T2 : g;
            uint256 opened;
            for (uint256 i = 0; i < 3; i++) {
                if (r.openResult[_k(r.seats[group][i], group)] != 0) opened++;
            }
            if (opened >= 2) continue;
            for (uint256 i = 0; i < 3; i++) {
                address a = r.seats[group][i];
                if (r.openResult[_k(a, group)] == 0 && _persona(m, gi, a) == Persona.Honest) _whyAbsent(m, gi, a);
            }
            _mustFail(
                x.owner,
                address(x.tc),
                data,
                opened == 0 ? TC_NoSubmissions.selector : TC_InsufficientSubmissions.selector,
                "R5: known problem #222 behaves differently: a fix, or a new bug?"
            );
            return _stuck(m, tier2 ? "stuck: final batch did not answer (#222)" : "stuck: a batch did not answer (#222)");
        }
        _open(m, data);
        if (n > 0) {
            address late = r.seats[tier2 ? T2 : 0][0];
            _mustFail(
                late,
                address(x.tc),
                tier2
                    ? abi.encodeCall(x.tc.revealT2Aggregation, (gi, 0, keccak256("late"), _salt(late)))
                    : abi.encodeCall(x.tc.revealT1Aggregation, (gi, 0, keccak256("late"), _salt(late))),
                tier2 ? TC_T2RevealPhaseNotOpen.selector : TC_T1RevealPhaseNotOpen.selector,
                "R10: a result was opened after its phase"
            );
        }
        for (uint256 g = 0; g < n; g++) _accept(m, gi, tier2 ? T2 : g);
    }

    /// @dev The result most people opened stands. A tie goes to the one that
    ///      comes first in the batch's random order (white paper 5.1 step 8).
    function _accept(uint256 m, uint256 gi, uint256 group) internal {
        Round storage r = rounds[m][gi];
        bytes32[3] memory got;
        uint256 honest;
        for (uint256 i = 0; i < 3; i++) {
            got[i] = r.openResult[_k(r.seats[group][i], group)];
            if (got[i] == r.truthResult[group]) honest++;
        }
        bytes32 best;
        uint256 most;
        for (uint256 i = 0; i < 3; i++) {
            if (got[i] == 0) continue;
            uint256 votes;
            for (uint256 j = 0; j < 3; j++) {
                if (got[j] == got[i]) votes++;
            }
            if (votes > most) (most, best) = (votes, got[i]);
        }
        bool closed;
        bytes32 result;
        if (group == T2) (,, closed, result) = models[m].tc.getTier2Batch(gi, 0);
        else (,,, closed, result) = models[m].tc.getTier1Batch(gi, group);
        assertTrue(closed && result != 0, "R5: a batch closed without a result");
        assertEq(result, best, "R6: the accepted result is not the most common one");
        if (honest >= 2) assertEq(result, r.truthResult[group], "R6: a minority chose the result");
        r.accepted[group] = result;
        r.acceptedAt[group] = vm.getBlockTimestamp();
        if (result != r.truthResult[group]) _note("a false result was accepted");
    }

    // ── 7. Penalties ─────────────────────────────────────────────────────────

    function _penalizeAuditors(uint256 m, uint256 gi, Round storage r) internal {
        uint256 n = r.auditBatches * 3;
        uint256[] memory before = new uint256[](n);
        r.finalScoreSet = 1 + gi % 100;
        _must(
            models[m].owner,
            address(models[m].tc),
            abi.encodeCall(models[m].tc.setTier2Score, (gi, r.finalScoreSet)),
            "R5: the owner could not record the new model's score"
        );
        assertEq(models[m].tc.getTier2Score(gi), r.finalScoreSet, "R5: the new model's score went astray");
        for (uint256 i = 0; i < n; i++) {
            address a = r.auditSeats[i / 3][i % 3];
            // 0 marks someone this rule can't speak for.
            if (_didAllScoring(m, gi, i / 3, a)) before[i] = stake.slashableStakeOf(a);
            _penalizeAuditor(m, gi, i / 3, a);
        }
        _open(m, abi.encodeCall(models[m].tc.slashAuditors, (gi)));
        for (uint256 i = 0; i < n; i++) {
            if (before[i] == 0) continue;
            address a = r.auditSeats[i / 3][i % 3];
            assertEq(stake.slashableStakeOf(a), before[i], "R3: an honest auditor was punished");
        }
        _checkStakes("R4: penalties for auditors are wrong");
    }

    /// @dev Scored every update truthfully, next to a majority of honest answers.
    function _didAllScoring(uint256 m, uint256 gi, uint256 b, address a) internal view returns (bool) {
        Round storage r = rounds[m][gi];
        if (_persona(m, gi, a) == Persona.Cheats) return false;
        for (uint256 j = 0; j < r.auditUpdates[b].length; j++) {
            uint256 u = r.auditUpdates[b][j];
            if (r.openScore[_k(a, u)] == 0 || !_honestMajority(m, gi, b, u)) return false;
        }
        return true;
    }

    /// @dev Why an honest person has no answer. They must have tried and been
    ///      refused because of their stake; anything else is a mistake here.
    function _whyAbsent(uint256 m, uint256 gi, address a) internal {
        assertTrue(blocked[keccak256(abi.encode(m, gi, a))], "R3: an honest person was charged, but never got a turn");
        if (jailedUntil[a] != 0) _note("honest but absent: in jail for something earlier");
        else if (leaving[a] != 0) _note("honest but absent: asked to leave, or part of the stake");
        else if (staked[a] < MIN_STAKE) _note("honest but absent: an earlier penalty left too little stake");
        else _note("honest but absent: away for a time, back now");
    }

    function _penalizeAuditor(uint256 m, uint256 gi, uint256 b, address a) internal {
        Round storage r = rounds[m][gi];
        bool far;
        bool outvoted;
        for (uint256 j = 0; j < r.auditUpdates[b].length; j++) {
            uint256 u = r.auditUpdates[b][j];
            if (r.openScore[_k(a, u)] == 0) {
                // Everyone who was willing got their turn, so this was a choice,
                // or the price of an earlier one (jail, or too little stake).
                if (_persona(m, gi, a) == Persona.Honest) _whyAbsent(m, gi, a);
                _missedDuty(a, address(models[m].ta), gi);
                return;
            }
            if (_farFromMiddle(r, b, a, u)) {
                far = true;
                if (!_honestMajority(m, gi, b, u)) outvoted = true;
            }
        }
        if (!far || !models[m].strict) return;
        if (_persona(m, gi, a) != Persona.Cheats) {
            assertTrue(outvoted, "R3: an honest auditor was punished");
        }
        _penalize(a, MIN_STAKE);
        _note("penalty: score far from the middle");
    }

    function _farFromMiddle(Round storage r, uint256 b, address a, uint256 u) internal view returns (bool) {
        if (_answers(r, b, u) < 2) return false;
        uint256 s = (r.openScore[_k(a, u)] - 1) >> 1;
        uint256 mid = r.median[u];
        return (s > mid ? s - mid : mid - s) > 40;
    }

    function _answers(Round storage r, uint256 b, uint256 u) internal view returns (uint256 n) {
        for (uint256 i = 0; i < 3; i++) {
            if (r.openScore[_k(r.auditSeats[b][i], u)] != 0) n++;
        }
    }

    function _honestMajority(uint256 m, uint256 gi, uint256 b, uint256 u) internal view returns (bool) {
        Round storage r = rounds[m][gi];
        uint256 honest;
        for (uint256 i = 0; i < 3; i++) {
            address a = r.auditSeats[b][i];
            if (r.openScore[_k(a, u)] != 0 && _persona(m, gi, a) != Persona.Cheats) honest++;
        }
        return honest * 2 > _answers(r, b, u);
    }

    function _penalizeAggregators(uint256 m, uint256 gi, Round storage r) internal {
        Model storage x = models[m];
        uint256 n = (r.t1Batches + (r.hasT2 ? 1 : 0)) * 3;
        uint256[] memory before = new uint256[](n);
        for (uint256 g = 0; g < n / 3; g++) {
            uint256 group = g < r.t1Batches ? g : T2;
            bool majority = _truthful(r, group) >= 2;
            for (uint256 i = 0; i < 3; i++) {
                address a = r.seats[group][i];
                bytes32 got = r.openResult[_k(a, group)];
                if (majority && got == r.truthResult[group]) before[g * 3 + i] = stake.slashableStakeOf(a);
                if (got == 0) {
                    if (_persona(m, gi, a) == Persona.Honest) _whyAbsent(m, gi, a);
                    _missedDuty(a, address(x.tc), gi);
                } else if (got != r.accepted[group]) {
                    if (got == r.truthResult[group]) {
                        _note(
                            _agree(r, group)
                                ? "known unfair penalty: two cheats agreed against one honest (#194)"
                                : "known unfair penalty: no two answers matched, and a cheat came first (#433)"
                        );
                    }
                    _penalize(a, MIN_STAKE);
                    _note("penalty: different result");
                }
            }
        }
        _open(m, abi.encodeCall(x.tc.slashAggregators, (gi)));
        for (uint256 i = 0; i < n; i++) {
            if (before[i] == 0) continue;
            address a = r.seats[i / 3 < r.t1Batches ? i / 3 : T2][i % 3];
            assertEq(stake.slashableStakeOf(a), before[i], "R3: an honest aggregator was punished");
        }
        _checkStakes("R4: penalties for aggregators are wrong");
    }

    /// @dev Did at least two people give the accepted answer?
    function _agree(Round storage r, uint256 group) internal view returns (bool) {
        uint256 n;
        for (uint256 i = 0; i < 3; i++) {
            if (r.openResult[_k(r.seats[group][i], group)] == r.accepted[group]) n++;
        }
        return n >= 2;
    }

    function _truthful(Round storage r, uint256 group) internal view returns (uint256 n) {
        for (uint256 i = 0; i < 3; i++) {
            if (r.openResult[_k(r.seats[group][i], group)] == r.truthResult[group]) n++;
        }
    }

    /// @dev Everyone's stake, compared with the books. Anyone who lost stake
    ///      without a reason in the books shows up here.
    function _checkStakes(string memory why) internal view {
        for (uint256 i = 0; i < VALIDATORS; i++) {
            assertEq(stake.slashableStakeOf(validators[i]), staked[validators[i]], why);
        }
    }

    // ── 8. The end of the round ──────────────────────────────────────────────

    function _settle(uint256 m, uint256 gi, Round storage r) internal {
        Model storage x = models[m];
        _open(m, abi.encodeCall(x.tc.endGI, (gi)));
        r.ended = true;
        r.clientPool = x.split == 0 ? (r.pool * 6000) / 10_000 : 0;
        r.auditorPool = (r.pool * (x.split == 0 ? 2000 : 5500)) / 10_000;
        r.aggregatorPool = (r.pool * (x.split == 0 ? 1500 : 4000)) / 10_000;
        uint256 share = r.pool - r.clientPool - r.auditorPool - r.aggregatorPool;
        x.auditorHolds -= share;
        toTreasury += share;
        _note("rounds finished");
        if (r.hasT2) {
            (,, bool closed, bytes32 result) = x.tc.getTier2Batch(gi, 0);
            assertTrue(closed && result != 0, "R5: the round ended without its model");
            _note("rounds finished with a model");
        } else {
            _note("rounds finished without a model (#431)");
        }
    }

    function _release(uint256 m, uint256 gi) internal {
        Round storage r = rounds[m][gi];
        Model storage x = models[m];
        bytes memory data = abi.encodeCall(x.tc.releaseGIRegistrationSlots, (gi));
        if (!r.ended) {
            _mustFail(x.owner, address(x.tc), data, TC_GINotEnded.selector, "R8: places given back too early");
            return;
        }
        if (r.released) {
            _mustFail(x.owner, address(x.tc), data, TC_SlotsAlreadyReleased.selector, "R8: places given back twice");
            return;
        }
        _must(x.owner, address(x.tc), data, "R8: places could not be given back");
        r.released = true;
        for (uint256 i = 0; i < r.aggregators.length; i++) places[r.aggregators[i]]--;
        for (uint256 i = 0; i < r.auditors.length; i++) places[r.auditors[i]]--;
        _note("places given back");
    }
}
