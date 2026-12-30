// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {DINTaskCoordinator} from "../../src/DINTaskCoordinator.sol";
import {DINTaskAuditor} from "../../src/DINTaskAuditor.sol";
import {DinValidatorStake} from "../../src/DinValidatorStake.sol";
import {SystemBase} from "./SystemBase.sol";

/// @title The players and the test's own books.
/// @notice Everything the living test knows about who did what. The books are
///         kept here, from the players' actions and the published rules.
///         Only the outcome of a random draw is read from the contracts (who
///         got which seat, and which updates), and it is checked on the way in.
///         That's what lets the rules catch a contract that is wrong.
abstract contract SystemPlayers is SystemBase {
    uint256 internal constant VALIDATORS = 23;
    uint256 internal constant CLIENTS = 8;
    uint256 internal constant LIVE_MODELS = 2;
    uint256 internal constant MAX_MODELS = 5;

    /// @dev How a validator behaves for one round of one model.
    enum Persona {
        Honest, // does every job, truthfully
        Missing, // registers, then never shows up
        Copycat, // seals a copy of a neighbor's sealed answer, and can't open it
        Cheats, // seals and reveals a false answer
        Sloppy // skips one update when scoring
    }

    struct Model {
        DINTaskCoordinator tc;
        DINTaskAuditor ta;
        address owner;
        uint256 split; // 0: contract default 60/20/15/5; 1: launch plan, nothing to clients
        uint256 passMark;
        uint256 silentFor; // the owner ignores this many turns
        uint256 tries; // failed tries at the current step
        bool strict; // score-deviation penalty switched on
        bool disabled; // stopped by the representative
        bool stuck; // given up on, for a known reason
        uint256 drawBlock; // the block that decides the next draw
        // the test's own books for the money each contract should hold
        uint256 auditorHolds;
        uint256 coordinatorHolds;
    }

    struct Round {
        uint256 wantAggregators;
        uint256 wantAuditors;
        uint256 wantClients;
        address[] aggregators;
        address[] auditors;
        address[] clients;
        uint256[] truth; // the real quality of each update, 0-100
        // scoring
        uint256 auditBatches;
        mapping(uint256 => address[]) auditSeats;
        mapping(uint256 => uint256[]) auditUpdates;
        mapping(bytes32 => uint256) sealedScore; // (who, update) => packed answer, 0 = none
        mapping(bytes32 => uint256) openScore;
        mapping(address => uint256) scoresGiven;
        uint256 totalScoresGiven;
        uint256[] approved;
        mapping(uint256 => uint256) median;
        mapping(uint256 => bool) judged;
        uint256 totalApprovedScore;
        // combining; a "group" is a T1 batch number, or T2
        uint256 t1Batches;
        bool hasT2;
        mapping(uint256 => address[]) seats;
        mapping(uint256 => bytes32) truthResult;
        mapping(uint256 => bytes32) accepted;
        mapping(uint256 => uint256) acceptedAt;
        mapping(bytes32 => bytes32) sealedResult; // (who, group)
        mapping(bytes32 => bytes32) openResult;
        mapping(address => uint256) batchesDone;
        uint256 totalBatchesDone;
        // money
        uint256 pool;
        uint256 clientPool;
        uint256 auditorPool;
        uint256 aggregatorPool;
        uint256 paid;
        uint256 finalScoreSet;
        bool ended;
        bool released;
        mapping(address => bool) claimed;
    }

    uint256 internal constant T2 = type(uint256).max;

    /// @dev A challenge to a combined result.
    struct ResultDispute {
        uint256 model;
        uint256 gi;
        uint256 group;
        address challenger;
        uint256 bond;
        uint256 seedBlock;
        uint256 deadline;
        address[] fresh;
        uint256 refused; // times a recount could not be drawn
        uint8 stage; // 1 open, 2 upheld and waiting, 3 closed
        bool seeded;
    }

    /// @dev A challenge to an audit batch's test data.
    struct DataDispute {
        address challenger;
        uint256 bond;
        uint256 expires;
        bool active;
        bool awaitingNewData;
        uint256 version; // how many times the data was replaced
    }

    struct Miss {
        address by; // the contract that recorded it
        uint256 gi;
        uint256 at;
    }

    address[] internal validators;
    address[] internal clients;
    address internal outsider = makeAddr("outsider");
    address internal owner = makeAddr("modelOwner");

    Model[] internal models;
    mapping(uint256 => mapping(uint256 => Round)) internal rounds; // model => gi
    uint256[] internal live; // indexes of the models that can still move

    ResultDispute[] internal resultDisputes;
    mapping(bytes32 => bool) internal resultDisputed;
    mapping(bytes32 => DataDispute) internal dataDisputes;
    mapping(uint256 => mapping(address => uint256)) internal bondOwed; // model => who
    mapping(uint256 => mapping(address => uint256)) internal payOwed; // model => who

    // the books for the whole network
    uint256 internal minted;
    uint256 internal burned;
    uint256 internal toTreasury;
    uint256 internal issued;
    uint256 internal ethIn;
    uint256 internal registryFees;
    uint256 internal sweptShop;
    uint256 internal sweptRegistry;
    uint256 internal treasuryEth;
    uint256 internal validatorEth;
    mapping(address => uint256) internal staked; // active plus leaving
    mapping(address => uint256) internal leaving;
    mapping(address => uint256) internal leaveAt;
    mapping(address => uint256) internal jailedUntil;
    mapping(address => Miss[]) internal misses; // since the last escalation
    mapping(address => uint256) internal places;
    mapping(address => uint256) internal cashedOut;
    mapping(bytes32 => bool) internal blocked; // tried to work and was refused
    mapping(uint256 => uint256) internal roundsFunded; // model => rounds given issuance
    mapping(uint256 => mapping(uint256 => bool)) internal issuedFor;

    /// @notice What happened, so that a test can prove the players got around.
    mapping(string => uint256) public seen;

    bytes32 internal runSalt;
    uint256 internal mood; // 0 calm, 1 mixed, 2 rough
    uint256 internal placesPerStake; // 0 = no limit
    uint256 internal floorOfSecondModel; // the least stake to join model 1

    function _note(string memory what) internal {
        seen[what]++;
    }

    function _setUpPlayers() internal {
        _deployPlatform();
        for (uint256 i = 0; i < VALIDATORS; i++) {
            address v = makeAddr(string.concat("validator", vm.toString(i)));
            validators.push(v);
            uint256 got = _buy(v, 0.001 ether);
            minted += got;
            ethIn += 0.001 ether;
            vm.startPrank(v);
            token.approve(address(stake), type(uint256).max);
            stake.registerEncryptionKey(abi.encodePacked(keccak256(abi.encode("x25519", v))));
            vm.stopPrank();
            _stake(v, MIN_STAKE + (i % 4) * MIN_STAKE);
        }
        for (uint256 i = 0; i < CLIENTS; i++) {
            clients.push(makeAddr(string.concat("client", vm.toString(i))));
        }
        for (uint256 i = 0; i < LIVE_MODELS; i++) {
            _launch();
        }
    }

    function _launch() internal {
        registryFees += REGISTRATION_FEE;
        (DINTaskCoordinator tc, DINTaskAuditor ta) = _deployModel(owner);
        uint256 m = models.length;
        models.push(
            Model({
                tc: tc,
                ta: ta,
                owner: owner,
                split: m % 2,
                passMark: 50,
                silentFor: 0,
                tries: 0,
                strict: m % 2 == 1,
                disabled: false,
                stuck: false,
                drawBlock: 0,
                auditorHolds: 0,
                coordinatorHolds: 0
            })
        );
        live.push(m);
        vm.startPrank(owner);
        token.approve(address(ta), type(uint256).max);
        if (m % 2 == 1) {
            ta.setRewardSplit(DINTaskAuditor.RewardSplit(0, 5500, 4000, 500));
            ta.setS3SlashingEnabled(true);
        }
        vm.stopPrank();
        for (uint256 i = 0; i < VALIDATORS; i++) {
            vm.startPrank(validators[i]);
            token.approve(address(tc), type(uint256).max);
            token.approve(address(ta), type(uint256).max);
            vm.stopPrank();
        }
    }

    /// @dev The first number the fuzzer sends sets the character of the run.
    function _wake(uint256 seed) internal {
        if (runSalt != 0) return;
        runSalt = keccak256(abi.encode("run", seed));
        mood = uint256(runSalt) % 3;
        if (_pick(uint256(runSalt), "cap", 4) == 0) {
            placesPerStake = 2;
            vm.prank(rep);
            stake.setMaxConcurrentRegistrationsPerStakeUnit(2);
        }
        if (_pick(uint256(runSalt), "floor", 4) == 0) {
            vm.prank(rep);
            stake.setModelStakeBounds(1, 2 * MIN_STAKE, 100 * MIN_STAKE);
            floorOfSecondModel = 2 * MIN_STAKE;
        }
    }

    function _persona(uint256 m, uint256 gi, address v) internal view returns (Persona) {
        // Outside calm runs, two people never show up for anything they join.
        uint256 lazy = uint256(runSalt) % VALIDATORS;
        if (mood > 0 && (v == validators[lazy] || v == validators[(lazy + 1) % VALIDATORS])) return Persona.Missing;
        uint256 roll = uint256(keccak256(abi.encode(runSalt, m, gi, v))) % 100;
        uint256 honest = mood == 0 ? 96 : mood == 1 ? 90 : 80;
        if (roll < honest) return Persona.Honest;
        return Persona(1 + (uint256(keccak256(abi.encode(roll, v, gi))) % 4));
    }

    // ── small helpers ────────────────────────────────────────────────────────

    function _roll(uint256 seed, string memory tag) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed, tag)));
    }

    function _pick(uint256 seed, string memory tag, uint256 n) internal pure returns (uint256) {
        return _roll(seed, tag) % n;
    }

    function _k(address who, uint256 slot) internal pure returns (bytes32) {
        return keccak256(abi.encode(who, slot));
    }

    function _groupKey(uint256 m, uint256 gi, uint256 group) internal pure returns (bytes32) {
        return keccak256(abi.encode(m, gi, group));
    }

    function _in(address who, address[] storage list) internal view returns (bool) {
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == who) return true;
        }
        return false;
    }

    /// @dev By the published staking rules, may this validator work right now?
    ///      A jailed one must first wait out the jail and then either ask to
    ///      come back or change their stake.
    function _canWork(address v) internal view returns (bool) {
        return jailedUntil[v] == 0 && leaving[v] == 0 && staked[v] >= MIN_STAKE;
    }

    // ── stake, in the test's books ───────────────────────────────────────────

    function _stake(address v, uint256 amount) internal {
        vm.prank(v);
        stake.stake(amount);
        staked[v] += amount;
        bool wasIn = jailedUntil[v] != 0;
        _clearJail(v);
        if (wasIn && jailedUntil[v] == 0) _note("back from jail");
    }

    /// @dev Any change of stake after the jail time has passed ends the jail.
    function _clearJail(address v) internal {
        if (jailedUntil[v] != 0 && jailedUntil[v] <= vm.getBlockTimestamp()) jailedUntil[v] = 0;
    }

    /// @dev A penalty in the books: capped by what the person has, half burned,
    ///      half to the treasury.
    function _penalize(address v, uint256 amount) internal returns (uint256 taken) {
        taken = amount > staked[v] ? staked[v] : amount;
        if (taken == 0) return 0;
        uint256 active = staked[v] - leaving[v];
        if (taken > active) {
            leaving[v] -= taken - active;
            if (leaving[v] == 0) leaveAt[v] = 0;
        }
        staked[v] -= taken;
        _clearJail(v);
        burned += taken / 2;
        toTreasury += taken - taken / 2;
    }

    /// @dev A missed duty costs 30% of the minimum stake. The third for one
    ///      contract within five rounds, or the sixth anywhere within a week,
    ///      costs the full minimum and a week in jail, and starts the count again.
    function _missedDuty(address v, address by, uint256 gi) internal {
        uint256 nowTs = vm.getBlockTimestamp();
        misses[v].push(Miss(by, gi, nowTs));
        uint256 here;
        uint256 anywhere;
        for (uint256 i = 0; i < misses[v].length; i++) {
            Miss storage x = misses[v][i];
            if (x.by == by && gi - x.gi < 5) here++;
            if (nowTs - x.at < 7 days) anywhere++;
        }
        if (here >= 3 || anywhere >= 6) {
            _penalize(v, MIN_STAKE);
            jailedUntil[v] = nowTs + 7 days;
            delete misses[v];
            _note("jailed for repeated misses");
        } else {
            _penalize(v, (MIN_STAKE * 3000) / 10_000);
            _note("penalty: missed duty");
        }
    }

    function _forfeit(uint256 amount) internal {
        burned += amount / 2;
        toTreasury += amount - amount / 2;
    }
}
