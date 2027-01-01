// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import "./DINShared.sol";

interface IBurnableDinToken {
    function burn(uint256 amount) external;
}

/// @title DIN Task Auditor
/// @notice Handles auditor registration, local model submission, scoring, eligibility
///         determination, and auditor slashing for a single federated-learning model.
///         Deployed once per model alongside its paired DINTaskCoordinator.
contract DINTaskAuditor is Ownable, ReentrancyGuardTransient {
    using SafeERC20 for IERC20;

    /// @notice Canonical platform registry, fixed at deployment; review wiring before approval.
    ITaskModelRegistry public immutable modelRegistry;

    IDinValidatorStake public dinvalidatorStakeContract;

    IDINTaskCoordinator public dintaskcoordinatorContract;

    // Per-GI reward pool (task_210726_6 §3) -- replaces the old
    // totalDepositedRewards running total, which couldn't support the
    // "funded per-GI, settled per-GI" model MECHANISM_DESIGN §5 describes.
    mapping(uint256 => uint256) public giRewardPool;

    /// @notice DIN token used for reward deposits and payouts.
    /// @dev Deploy-time wiring, mirrors DINModelRegistry.setDinToken (task_210726_5).
    IERC20 public dinToken;

    /// @notice DAO-settable role split for reward distribution, basis points.
    /// @dev Default is the 60/20/15/5 proposal from MECHANISM_DESIGN §5 --
    ///      explicitly not final, pending Umer's P3-5.2 simulation.
    struct RewardSplit {
        uint16 clientBps;
        uint16 auditorBps;
        uint16 aggregatorBps;
        uint16 treasuryBps;
    }

    uint256 private constant BPS_DENOMINATOR = 10000;

    RewardSplit public rewardSplit =
        RewardSplit({
            clientBps: 6000,
            auditorBps: 2000,
            aggregatorBps: 1500,
            treasuryBps: 500
        });

    /// @notice Cumulative DIN routed out via burn + platform treasury: each
    ///         settled reward pool's treasury share plus every forfeited
    ///         test-data dispute bond / owner penalty (burned half included,
    ///         and the whole amount when slashTreasury is unset).
    /// @dev Observability only -- tokens leave the contract immediately
    ///      (_forwardToTreasury / _burnAndForward); nothing is held against it.
    uint256 public treasuryAccrued; // cumulative observability counter

    /// @notice Per-address claimable reward balance across all GIs.
    /// @dev Pull-payment only -- claimReward(gi) credits this per GI,
    ///      claimRewards() is the only function that ever transfers out of it.
    mapping(address => uint256) public claimable;

    // ── Claim-pull reward settlement (BL-10) ─────────────────────────────────
    // settleRewards stores an O(1) snapshot of pool amounts at endGI time.
    // Per-participant shares are computed lazily in claimReward(gi).
    // Totals (totalApprovedScore, totalAuditWeight) are tracked incrementally
    // during the GI so settleRewards itself runs no participant loops.

    /// @notice Per-GI snapshot of pool amounts stored at settleRewards time.
    struct GIRewardSnapshot {
        uint256 clientPool;
        uint256 auditorPool;
        uint256 aggregatorPool;
        // Sum of aggregatorWeight over all aggregators for this GI, supplied
        // by the coordinator at settle time -- the divisor for each
        // aggregator's weighted share in claimReward (BL-10, #125).
        uint256 aggregatorTotalWeight;
        bool settled;
    }
    mapping(uint256 => GIRewardSnapshot) public giRewardSnapshot;

    /// @notice Running sum of finalMedianScore for approved==true submissions,
    ///         incremented in finalizeEvaluation when a model is first approved.
    mapping(uint256 => uint256) public giTotalApprovedScore;

    /// @notice Running total hasAuditedLM count across all auditors for a GI,
    ///         incremented in revealAuditScore.
    mapping(uint256 => uint256) public giTotalAuditWeight;

    /// @notice Per-auditor hasAuditedLM count for a GI, incremented in revealAuditScore.
    mapping(uint256 => mapping(address => uint256)) internal auditorGIWeight;

    /// @notice Whether a participant has already called claimReward for a GI.
    mapping(uint256 => mapping(address => bool)) public rewardClaimed;

    uint MAX_LM_SUBMISSIONS = 10000;
    uint256 public constant MAX_REGISTERED_AUDITORS = 300;

    mapping(uint => address[]) internal dinAuditors;

    // Track if an address is registered for a given _GI
    mapping(uint => mapping(address => bool)) public isRegisteredAuditor;

    struct LMSubmission {
        address client;
        bytes32 modelCID;
        uint40 submittedAt;
        bool eligible; // majority vote result (basic conformance)
        bool evaluated; // scoring quorum reached & finalMedianScore computed
        bool approved; // approvedForAggregation (finalMedianScore >= passScore)
        uint256 finalMedianScore; // 0..100, Canonical per-model score for both S3 slashing and the reward basis.
    }

    // Per-round params (tune for demo vs spec)
    struct Params {
        uint256 auditorsPerBatch; // demo: 3, spec: 10
        uint256 modelsPerBatch; // demo: 3, spec: 100
        uint256 minEligibilityQuorum; // e.g., 2 for demo, 7 for spec(≈2/3)
        uint256 minScoreQuorum; // e.g., 2 for demo, 7 for spec
        uint256 passScore; // 0..100
        uint256 MIN_MODELS_PER_BATCH;
    }

    Params public params;

    /// @notice S3 auditor-deviation threshold (task_210726_6 §1d), on the
    ///         same 0-100 scale as scores. `|auditorScore - median| >
    ///         s3DeviationThreshold` is computed and emitted via
    ///         AuditorScoreDeviation in finalizeEvaluation. Whether it also
    ///         gates slashing in slashAuditors is controlled separately by
    ///         s3SlashingEnabled -- MECHANISM_DESIGN.md §6: "start with a
    ///         wide threshold + warning-only shadow mode for the first weeks
    ///         of DevNet 2.0, then tighten" once empirically validated. This
    ///         placeholder default (40, i.e. a 40-point swing on a 0-100
    ///         scale) is deliberately wide and is NOT a validated production
    ///         value -- don't treat it as tuned.
    uint256 public s3DeviationThreshold = 40;

    /// @notice Whether S3 (auditor score deviation) actually triggers
    ///         slashing in slashAuditors, as opposed to only being observable
    ///         via AuditorScoreDeviation events. Defaults to false (shadow
    ///         mode): the threshold must be empirically validated before it
    ///         is allowed to cost auditors stake, per MECHANISM_DESIGN.md §6.
    bool public s3SlashingEnabled = false;

    /// @notice S1 liveness-fault slash fraction in basis points (1–10000).
    ///         Applied to AUD_NO_VOTE (missed audit vote) slashes only.
    ///         S3 deviation slashes keep a full minStake() amount regardless.
    ///         30% default: three consecutive misses ~= full floor stake,
    ///         severe without expelling a validator for a single liveness fault.
    ///         Matches the s3DeviationThreshold / setS3DeviationThreshold
    ///         governance pattern. DAO-settable.
    uint256 public s1SlashFractionBps = 3000;

    event S3DeviationThresholdUpdated(
        uint256 oldThreshold,
        uint256 newThreshold
    );
    event S3SlashingEnabledUpdated(bool oldValue, bool newValue);
    event S1SlashFractionBpsUpdated(uint256 oldBps, uint256 newBps);
    event AuditorScoreDeviation(
        uint256 indexed gi,
        uint indexed batchId,
        uint modelIndex,
        address indexed auditor,
        uint256 auditorScore,
        uint256 medianScore,
        uint256 deviation,
        bool exceedsThreshold
    );

    /// @notice Updates the S3 shadow-mode deviation threshold.
    /// @dev Changing this does not by itself turn on slashing -- see
    ///      s3SlashingEnabled. While s3SlashingEnabled is false this only
    ///      changes what AuditorScoreDeviation reports as `exceedsThreshold`.
    /// @param newThreshold New deviation threshold, 0..100 scale.
    function setS3DeviationThreshold(uint256 newThreshold) external onlyOwner {
        if (newThreshold > 100) revert TA_InvalidDeviationThreshold();
        uint256 old = s3DeviationThreshold;
        s3DeviationThreshold = newThreshold;
        emit S3DeviationThresholdUpdated(old, newThreshold);
    }

    /// @notice Turns S3 slashing on or off in slashAuditors.
    /// @dev Gate for exiting shadow mode. Enable only once
    ///      s3DeviationThreshold has been empirically validated against real
    ///      audit-score variance (MECHANISM_DESIGN.md §6) -- enabling this
    ///      with an untuned threshold risks slashing honest auditors whose
    ///      scores legitimately vary across audit test sets.
    /// @param enabled True to make deviation beyond s3DeviationThreshold
    ///        slash-worthy in slashAuditors; false to return to shadow mode.
    function setS3SlashingEnabled(bool enabled) external onlyOwner {
        bool old = s3SlashingEnabled;
        s3SlashingEnabled = enabled;
        emit S3SlashingEnabledUpdated(old, enabled);
    }

    /// @notice Updates the S1 liveness-fault slash fraction.
    /// @dev Only affects AUD_NO_VOTE slashes. S3 deviation slashes keep
    ///      the full minStake() amount. Setting to 10000 restores the previous
    ///      flat-minStake behavior.
    /// @param bps New fraction in basis points (1–10000).
    function setS1SlashFractionBps(uint256 bps) external onlyOwner {
        if (bps == 0 || bps > 10_000) revert TA_InvalidSlashFraction();
        uint256 old = s1SlashFractionBps;
        s1SlashFractionBps = bps;
        emit S1SlashFractionBpsUpdated(old, bps);
    }

    mapping(uint => LMSubmission[]) public lmSubmissions;

    ///  GI  ➜  submitter  ➜  bool
    mapping(uint => mapping(address => bool)) public clientHasSubmitted;
    mapping(uint => mapping(address => uint)) public clientSubmissionIndex;

    struct AuditBatch {
        uint batchId;
        address[] auditors;
        uint[] modelIndexes;
        bytes testDataCID; // encryptedCID = AES-256-GCM(K, rawCID || Sign(ownerSK, rawCID))
    }

    mapping(uint256 => AuditBatch[]) internal auditBatches;

    mapping(uint => mapping(uint => mapping(address => bool)))
        public isBatchAuditor;

    mapping(uint => mapping(uint => mapping(uint => bool)))
        public isBatchModelIndex;

    mapping(uint256 => mapping(uint => mapping(address => mapping(uint => uint256)))) // GI // batchId // auditor // modelIndex // score
        public auditScores;

    mapping(uint256 => mapping(uint => mapping(address => mapping(uint => bool)))) // GI // batchId // auditor // modelIndex // eligible
        public LMeligibleVote;

    mapping(uint256 => mapping(uint => mapping(address => mapping(uint => bool)))) // GI // batchId // auditor // modelIndex // has voted
        public hasAuditedLM;

    // Commit-then-reveal (task_210726_6 §2a). commitHash =
    // keccak256(abi.encode(score, vote, salt, auditor, gi, batchId, modelIndex)):
    // binding the auditor and (gi, batchId, modelIndex) stops a peer copying
    // another auditor's commit hash and reveal (issue #192).
    // hasCommittedLM is distinct from hasAuditedLM: hasAuditedLM is set only
    // on a successful reveal and remains the single source of truth for
    // quorum/median counting, exactly as before -- an auditor who commits
    // but never reveals has hasCommittedLM=true, hasAuditedLM=false, and is
    // therefore excluded from quorum/median counting and slashAuditors'
    // "missed vote" check the same way a total non-participant already was,
    // with no extra logic needed to avoid "silently corrupting quorum
    // counting."
    mapping(uint256 => mapping(uint => mapping(address => mapping(uint => bytes32)))) // GI // batchId // auditor // modelIndex // commitHash
        public auditScoreCommits;

    mapping(uint256 => mapping(uint => mapping(address => mapping(uint => bool)))) // GI // batchId // auditor // modelIndex // has committed
        public hasCommittedLM;

    // §2b: per-validator encrypted test-data key mapping. GI => batchId =>
    // auditor => that auditor's copy of the test-data decryption key,
    // encrypted to their public key off-chain. Populated in
    // assignAuditTestDataset. On-chain plumbing only -- no dincli/Python
    // decryption change, per the task's explicit scope boundary.
    mapping(uint256 => mapping(uint => mapping(address => bytes))) // GI // batchId // auditor // encrypted key
        public encryptedTestDataKey;

    // task_240826_10 §B — test-data dispute resolution.
    // commitment = keccak256(abi.encodePacked(gi, batchId, keccak256(K), keccak256(plaintext)))
    // stored at assignAuditTestDataset time; checked at resolveTestDataDispute.
    mapping(uint256 => mapping(uint256 => bytes32)) public testDataCommitments;

    struct DisputeRecord {
        address disputer;
        uint256 bond;
        uint256 expiresAtBlock;
        bool active;
        bool pendingReassignment;
    }
    mapping(uint256 => mapping(uint256 => DisputeRecord)) public testDataDisputes;

    // Non-zero by default so each dispute attempt costs something (issue #205);
    // matches DINTaskCoordinator.disputeBond. Revisit with issue #155's values.
    uint256 public disputeBondAmount = 100 * 1e18; // DIN; owner-settable
    uint256 public disputeWindowBlocks = 7200;  // ~1 day on Optimism (~2s blocks)
    uint256 public disputePenaltyBps = 2500;    // 25% of giRewardPool[gi] forfeited on owner loss (none once the GI is settled)

    modifier onlyAssignedAuditor(
        uint256 gi,
        uint batchId,
        uint modelIndex
    ) {
        if (batchId >= auditBatches[gi].length) revert TA_BatchDoesNotExist();

        // Check that the auditor is in the batch's auditors list
        if (!isBatchAuditor[gi][batchId][msg.sender])
            revert TA_NotAssignedAuditor();

        // Validate modelIndex is in the allowed list
        if (!isBatchModelIndex[gi][batchId][modelIndex])
            revert TA_InvalidModelIndex();

        _;
    }

    modifier onlyCurrentGI(uint _GI) {
        if (_GI != dintaskcoordinatorContract.GI()) revert TA_WrongGI();
        _;
    }

    event RewardDeposited(
        uint256 indexed gi,
        address indexed depositor,
        uint256 amount
    );
    event DinTokenSet(address indexed dinToken);
    event RewardSplitUpdated(RewardSplit split);
    event RewardsSettled(
        uint256 indexed gi,
        uint256 clientPool,
        uint256 auditorPool,
        uint256 aggregatorPool,
        uint256 treasuryShare
    );
    event RewardsClaimed(address indexed claimant, uint256 amount);

    event DINAuditorRegistered(uint indexed GI, address indexed auditor);

    event AuditScoreSubmitted(
        uint256 indexed gi,
        uint indexed batchId,
        address indexed auditor,
        uint modelIndex,
        uint256 score
    );

    event AuditScoreCommitted(
        uint256 indexed gi,
        uint indexed batchId,
        address indexed auditor,
        uint modelIndex,
        bytes32 commitHash
    );

    event EncryptedTestDataKeysAssigned(
        uint256 indexed gi,
        uint indexed batchId,
        bytes testDataCID,
        uint256 auditorCount
    );
    event TestDataCommitmentStored(uint256 indexed gi, uint256 indexed batchId, bytes32 commitment);
    event TestDataDisputeOpened(uint256 indexed gi, uint256 indexed batchId, address indexed disputer, uint256 bond, uint256 expiresAtBlock);
    event TestDataDisputeResolvedFalse(uint256 indexed gi, uint256 indexed batchId, address indexed disputer, uint256 bondForfeited);
    event TestDataDisputeUpheld(uint256 indexed gi, uint256 indexed batchId, address indexed disputer, uint256 bondReturned, uint256 ownerPenalty);
    event BatchPendingReassignment(uint256 indexed gi, uint256 indexed batchId);
    /// @dev Emitted when an unanswered dispute is closed after its window; it is
    ///      then upheld (TestDataDisputeUpheld follows). Issue #205.
    event DisputeExpired(uint256 indexed gi, uint256 indexed batchId);

    event EligibilityVoted(
        uint256 indexed gi,
        uint indexed batchId,
        uint indexed modelIndex,
        address auditor,
        bool vote
    );

    event EligibilityFinalized(
        uint256 indexed gi,
        uint indexed batchId,
        uint indexed modelIndex,
        bool eligible,
        uint totalVotes
    ); // eligible: final eligibility decision, totalVotes: number of auditors who voted

    event AuditorsBatchAuto(uint indexed GI, uint indexed batchId);
    event AuditorsBatchesCreated(uint indexed GI, uint batchCount);
    event PassScoreUpdated(uint256 oldScore, uint256 newScore);
    event AuditorSlashed(
        uint256 indexed gi,
        uint indexed batchId,
        address indexed auditor,
        bytes32 reason,
        uint256 requested,
        uint256 actual
    );
    event LocalModelSubmitted(uint indexed GI, uint indexed modelIndex, address indexed client, bytes32 modelCID);

    /// @notice Model registry ID this auditor manages.
    /// @dev Mirrors DINTaskCoordinator.modelId — used to look up per-model stake floors.
    uint256 public immutable modelId;

    /// @notice Deploys the auditor, wiring it to the validator stake and coordinator contracts.
    /// @dev Batch parameters are set to demo defaults (3 auditors/batch, 3 models/batch,
    ///      quorum of 2, pass score of 50). The model owner can adjust pass score via
    ///      updatePassScore. Rejects a zero address for either dependency (L-6):
    ///      this contract is non-upgradeable, so a bad deploy means a full
    ///      redeploy, not a fix.
    /// @param _dinvalidatorStakeContract_address Address of the DinValidatorStake proxy.
    /// @param _dintaskcoordinator_contract_address Address of the paired DINTaskCoordinator.
    /// @param modelId_ Model registry ID for this deployment, used for per-model stake enforcement.
    /// @param modelRegistry_ Canonical DINModelRegistry proxy; cannot be changed after deployment.
    constructor(
        address _dinvalidatorStakeContract_address,
        address _dintaskcoordinator_contract_address,
        uint256 modelId_,
        address modelRegistry_
    ) Ownable(msg.sender) {
        if (
            _dinvalidatorStakeContract_address == address(0) ||
            _dintaskcoordinator_contract_address == address(0) ||
            modelRegistry_.code.length == 0
        ) revert TA_InvalidAddress();
        dinvalidatorStakeContract = IDinValidatorStake(
            _dinvalidatorStakeContract_address
        );
        dintaskcoordinatorContract = IDINTaskCoordinator(
            _dintaskcoordinator_contract_address
        );
        modelId = modelId_;
        modelRegistry = ITaskModelRegistry(modelRegistry_);

        params = Params({
            auditorsPerBatch: 3,
            modelsPerBatch: 3,
            minEligibilityQuorum: 2,
            minScoreQuorum: 2,
            passScore: 50,
            MIN_MODELS_PER_BATCH: 2
        });
    }

    /// @notice Checks registry approval, enabled status and funding before a new GI.
    /// @dev Only the paired coordinator calls this, from both startGI overloads,
    ///      before any mutation. Reverse lookup uses the approved ID rather than
    ///      the constructor's anticipated stake-floor ID. Registry failures revert
    ///      closed. In-flight phases, settlement and claims remain available.
    /// @param gi Next GI whose reward pool must be funded.
    function validateGIStart(uint256 gi) external view onlyTaskCoordinator {
        (bool exists, uint256 registeredId) = modelRegistry.getModelIdByTaskAuditor(address(this));
        if (!exists) revert TA_ModelNotRegistered();
        if (modelRegistry.modelDisabled(registeredId)) revert TA_ModelDisabled(registeredId);
        if (giRewardPool[gi] == 0) revert TC_GIRewardPoolNotFunded();
    }

    /// @notice Wires the DIN token used for reward deposits and payouts.
    /// @dev onlyOwner, freely re-settable (mirrors DINModelRegistry.setDinToken
    ///      / the existing setFees-style setters elsewhere in this codebase --
    ///      no one-shot restriction). Must be called before depositRewards or
    ///      claimRewards will work; deploy-time wiring, same operational
    ///      responsibility as DinCoordinator.updateValidatorStakeContract.
    /// @param dinToken_ Address of the DIN token (DinToken proxy).
    function setDinToken(address dinToken_) external onlyOwner {
        if (dinToken_ == address(0)) revert TA_InvalidAddress();
        dinToken = IERC20(dinToken_);
        emit DinTokenSet(dinToken_);
    }

    /// @notice Updates the DAO-settable reward role split.
    /// @dev Sum of all four fields must equal exactly 10000 bps. These
    ///      percentages are explicitly not final (task_210726_6 §3) --
    ///      pending Umer's P3-5.2 simulation at 10-50 validators / 100-500
    ///      clients per model.
    /// @param newSplit New RewardSplit; fields must sum to 10000.
    function setRewardSplit(RewardSplit calldata newSplit) external onlyOwner {
        uint256 sum = uint256(newSplit.clientBps) +
            newSplit.auditorBps +
            newSplit.aggregatorBps +
            newSplit.treasuryBps;
        if (sum != BPS_DENOMINATOR) revert TA_InvalidRewardSplit();
        rewardSplit = newSplit;
        emit RewardSplitUpdated(newSplit);
    }

    /// @notice Funds the reward pool for a specific Global Iteration.
    /// @dev Pulls `amount` DIN from the caller via safeTransferFrom -- caller
    ///      must have approved this contract first. Anyone may fund any GI's
    ///      pool (typically the model owner, but not restricted to them --
    ///      matches the "market-set pool" framing in MECHANISM_DESIGN §5,
    ///      nothing stops a third party topping up a pool they care about).
    ///      DINTaskCoordinator._startGI calls validateGIStart(_GI) as a
    ///      precondition before that GI can start.
    ///
    ///      `gi` must be the current GI or a future one: GI only ever moves
    ///      forward (DINTaskCoordinator._startGI requires _GI == GI + 1 and
    ///      never allows re-starting an earlier index), so a deposit tagged
    ///      with a `gi` that has already passed could never be started,
    ///      settled, or claimed -- it would just sit in this contract's
    ///      balance forever with no sweep path. Rejecting that case here is
    ///      cheap and catches both a mistyped GI number and a genuinely
    ///      unreachable one.
    ///
    ///      The current GI is also refused once settleRewards has run: claims
    ///      pay from giRewardSnapshot, so a later deposit would never reach
    ///      anyone. DinEmission.fundGI deposits through here, so this covers
    ///      emission funding too.
    /// @param gi GI index to fund. Must be >= the coordinator's current GI and not yet settled.
    /// @param amount DIN amount to deposit, in wei (18 decimals).
    function depositRewards(uint256 gi, uint256 amount) external {
        if (amount == 0) revert TA_AmountMustBePositive();
        if (gi == 0 || gi < dintaskcoordinatorContract.GI())
            revert TA_InvalidRewardGI();
        if (giRewardSnapshot[gi].settled) revert TA_RewardsAlreadySettled();
        dinToken.safeTransferFrom(msg.sender, address(this), amount);
        giRewardPool[gi] += amount;
        emit RewardDeposited(gi, msg.sender, amount);
    }

    /// @dev Bounds- and id-checked batch lookup shared by the test-data paths.
    function _batchAt(uint256 gi, uint256 batchId) internal view returns (AuditBatch storage batch) {
        if (batchId >= auditBatches[gi].length) revert TA_BatchDoesNotExist();
        batch = auditBatches[gi][batchId];
        if (batch.batchId != batchId) revert TA_BatchIDMismatch();
    }

    /// @dev Burns 50% of `amount` and forwards 50% to the platform slash-treasury
    ///      (`dinvalidatorStakeContract.slashTreasury()`). Burns both halves when
    ///      the slash-treasury is unset. Increments `treasuryAccrued` for observability.
    function _burnAndForward(uint256 amount) internal {
        if (amount == 0) return;
        uint256 burnAmt = amount / 2;
        IBurnableDinToken(address(dinToken)).burn(burnAmt);
        treasuryAccrued += burnAmt;
        _forwardToTreasury(amount - burnAmt);
    }

    /// @dev Forwards `amount` in full to the platform slash-treasury.
    ///      Burns the full amount when the treasury is unset.
    ///      Used for protocol-fee shares (settleRewards), not forfeitures.
    ///      Increments `treasuryAccrued` for observability.
    function _forwardToTreasury(uint256 amount) internal {
        if (amount == 0) return;
        address treasury = dinvalidatorStakeContract.slashTreasury();
        if (treasury != address(0)) {
            dinToken.safeTransfer(treasury, amount);
        } else {
            IBurnableDinToken(address(dinToken)).burn(amount);
        }
        treasuryAccrued += amount;
    }

    /// @notice Stores the per-GI reward pool snapshot at endGI time.
    /// @dev Restricted to the paired DINTaskCoordinator, called once from
    ///      endGI() after GIstate reaches AggregatorsSlashed. No participant
    ///      loops run here — pool totals (giTotalApprovedScore,
    ///      giTotalAuditWeight, auditorGIWeight) were tracked incrementally
    ///      during the GI in finalizeEvaluation and revealAuditScore (BL-10).
    ///      Per-participant shares are computed lazily in claimReward(gi).
    ///
    ///      Split basis, per task_210726_6 §3:
    ///      - Clients: proportional to finalMedianScore among approved==true
    ///        submissions (computed at claim time via giTotalApprovedScore).
    ///      - Auditors: proportional to hasAuditedLM vote count stored in
    ///        auditorGIWeight (computed at claim time via giTotalAuditWeight).
    ///      - Aggregators: proportional to per-(aggregator, finalized-batch)
    ///        weight tracked in DINTaskCoordinator.aggregatorWeight; only the
    ///        scalar total is snapshotted here, each aggregator's own weight
    ///        is read cross-contract at claim time. An aggregator credited
    ///        for both a T1 and the T2 batch earns proportionally more,
    ///        matching the pre-#125 duplicate-array-entry weighting
    ///        (task_210726_6 §3) that the flat per-address split dropped.
    ///      - Treasury: remainder (rounding dust absorbed here, same as
    ///        DinFeeRouter's publicGoods-absorbs-dust pattern).
    ///
    ///      This function runs no loops at all (BL-10): the aggregator array
    ///      it used to iterate is replaced by the coordinator-supplied
    ///      scalar aggregatorTotalWeight.
    /// @param gi GI index to settle.
    /// @param aggregatorTotalWeight Sum of DINTaskCoordinator.aggregatorWeight
    ///        over every aggregator for this GI -- the divisor for each
    ///        aggregator's weighted share.
    function settleRewards(
        uint256 gi,
        uint256 aggregatorTotalWeight
    ) external onlyTaskCoordinator onlyCurrentGI(gi) {
        uint256 pool = giRewardPool[gi];

        RewardSplit memory split = rewardSplit;
        uint256 clientPool    = (pool * split.clientBps)      / BPS_DENOMINATOR;
        uint256 auditorPool   = (pool * split.auditorBps)     / BPS_DENOMINATOR;
        uint256 aggregatorPool = (pool * split.aggregatorBps) / BPS_DENOMINATOR;
        uint256 treasuryShare = pool - clientPool - auditorPool - aggregatorPool;

        _forwardToTreasury(treasuryShare);

        giRewardSnapshot[gi] = GIRewardSnapshot({
            clientPool:            clientPool,
            auditorPool:           auditorPool,
            aggregatorPool:        aggregatorPool,
            aggregatorTotalWeight: aggregatorTotalWeight,
            settled:               true
        });

        emit RewardsSettled(gi, clientPool, auditorPool, aggregatorPool, treasuryShare);
    }

    /// @notice Computes and credits the caller's reward share for a settled GI.
    /// @dev Per-participant O(1) computation from the snapshot and incremental
    ///      totals stored during the GI. Credits claimable[msg.sender] — call
    ///      claimRewards() afterward to transfer. One call per (gi, participant):
    ///      rewardClaimed[gi][msg.sender] prevents double-crediting.
    /// @param gi GI index to claim for. Must already be settled via endGI.
    function claimReward(uint256 gi) external {
        GIRewardSnapshot storage snap = giRewardSnapshot[gi];
        if (!snap.settled)                 revert TA_RewardsNotSettled();
        if (rewardClaimed[gi][msg.sender]) revert TA_RewardAlreadyClaimed();
        rewardClaimed[gi][msg.sender] = true;

        uint256 amount;

        // Client share: proportional to finalMedianScore among approved submissions.
        uint256 totalApproved = giTotalApprovedScore[gi];
        if (clientHasSubmitted[gi][msg.sender] && totalApproved > 0) {
            LMSubmission storage sub =
                lmSubmissions[gi][clientSubmissionIndex[gi][msg.sender]];
            if (sub.approved) {
                amount += (snap.clientPool * sub.finalMedianScore) / totalApproved;
            }
        }

        // Auditor share: proportional to per-auditor weight stored at reveal time.
        uint256 totalWeight = giTotalAuditWeight[gi];
        if (totalWeight > 0) {
            uint256 weight = auditorGIWeight[gi][msg.sender];
            if (weight > 0) {
                amount += (snap.auditorPool * weight) / totalWeight;
            }
        }

        // Aggregator share: proportional to per-(aggregator, finalized-batch)
        // weight held in the coordinator. Read cross-contract here (one O(1)
        // SLOAD via call) rather than snapshotting every aggregator's weight
        // at settle time, which would reintroduce the settlement loop BL-10
        // removed. An aggregator in both a T1 and the T2 batch has weight 2
        // and earns twice a weight-1 aggregator's share -- the flat
        // per-address split this replaces paid them only once, stranding the
        // difference.
        uint256 aggTotalWeight = snap.aggregatorTotalWeight;
        if (aggTotalWeight > 0) {
            uint256 aggWeight = dintaskcoordinatorContract.aggregatorWeight(
                gi,
                msg.sender
            );
            if (aggWeight > 0) {
                amount += (snap.aggregatorPool * aggWeight) / aggTotalWeight;
            }
        }

        if (amount == 0) revert TA_NoRewardEarned();
        claimable[msg.sender] += amount;
    }

    /// @notice Claims the caller's full accumulated reward balance.
    /// @dev Pull-payment pattern: zeroes the balance before transferring
    ///      (checks-effects-interactions), reverts on a zero balance rather
    ///      than silently no-op-ing. nonReentrant is defense-in-depth --
    ///      dinToken is a trusted, protocol-deployed ERC20 with no hooks --
    ///      but costs nothing here since ReentrancyGuardTransient uses
    ///      transient storage.
    function claimRewards() external nonReentrant {
        uint256 amount = claimable[msg.sender];
        if (amount == 0) revert TA_NoRewardsToClaim();
        claimable[msg.sender] = 0;
        dinToken.safeTransfer(msg.sender, amount);
        emit RewardsClaimed(msg.sender, amount);
    }

    /// @notice Updates the minimum average score a model must achieve to be approved.
    /// @dev Restricted to the paired DINTaskCoordinator. Called during startGI when
    ///      the two-argument overload is used.
    /// @param newPassScore New pass score in the range [0, 100].
    function updatePassScore(
        uint256 newPassScore
    ) external onlyTaskCoordinator {
        if (newPassScore > 100) revert TA_InvalidPassScore();

        uint256 oldScore = params.passScore;
        params.passScore = newPassScore;

        emit PassScoreUpdated(oldScore, newPassScore);
    }

    /// @notice Registers the caller as an auditor for the current GI.
    /// @dev Caller must be an active validator; duplicate registrations revert.
    ///      The coordinator's GI state must be DINauditorsRegistrationStarted.
    ///      An address already registered as an aggregator for this GI is
    ///      refused (TA_DualRoleNotAllowed, issue No. 180). The check lives
    ///      here because aggregator registration (states 6-7) always comes
    ///      before auditor registration (8-9), so the coordinator side could
    ///      never see an auditor yet. It is per address: a second address with
    ///      its own stake can still register.
    /// @param _GI Current GI index.
    function registerDINAuditor(uint _GI) public onlyCurrentGI(_GI) {
        if (
            dintaskcoordinatorContract.GIstate() !=
            GIstates.DINauditorsRegistrationStarted
        ) revert TA_AuditorRegistrationNotOpen();
        if (isRegisteredAuditor[_GI][msg.sender])
            revert TA_AuditorAlreadyRegistered();
        if (dintaskcoordinatorContract.isDINAggregator(_GI, msg.sender))
            revert TA_DualRoleNotAllowed();
        if (dinAuditors[_GI].length >= MAX_REGISTERED_AUDITORS)
            revert TA_RegistrationCapReached();

        if (!dinvalidatorStakeContract.isValidatorActive(msg.sender)) {
            revert TA_AuditorNotActive();
        }

        // Per-model stake floor: enforced when the model owner has set a non-zero bound.
        uint256 floorMin = dinvalidatorStakeContract.getModelStakeMin(modelId);
        // Concurrent-registration cap: enforced when the DAO has set a non-zero value.
        uint256 capPerUnit = dinvalidatorStakeContract.maxConcurrentRegistrationsPerStakeUnit();
        if (floorMin > 0 || capPerUnit > 0) {
            // Single getStake() read shared by both checks below (issue #249 finding 1).
            uint256 stake = dinvalidatorStakeContract.getStake(msg.sender);
            if (floorMin > 0 && stake < floorMin)
                revert TA_StakeBelowModelFloor();
            if (capPerUnit > 0) {
                // Deliberate floor-division: the cap scales per whole
                // minStake() unit of stake, not a continuous fraction of it.
                // forge-lint: disable-next-line(divide-before-multiply)
                uint256 maxAllowed = (stake / dinvalidatorStakeContract.minStake()) * capPerUnit;
                if (dinvalidatorStakeContract.activeRegistrationCount(msg.sender) >= maxAllowed)
                    revert TA_ConcurrentRegistrationCapReached();
            }
        }

        dinAuditors[_GI].push(msg.sender);
        isRegisteredAuditor[_GI][msg.sender] = true;
        dinvalidatorStakeContract.incrementActiveRegistration(msg.sender);

        emit DINAuditorRegistered(_GI, msg.sender);
    }

    /// @notice Decrements the active-registration counter for every auditor in _GI.
    /// @dev Called by the paired DINTaskCoordinator's releaseGIRegistrationSlots
    ///      (not endGI itself, to keep endGI's gas cost O(1) per BL-10), so each
    ///      auditor's slot is released for future GIs. onlyTaskCoordinator
    ///      enforces the trust boundary.
    function decrementAuditorRegistrations(uint256 _GI) external onlyTaskCoordinator {
        address[] storage auditors = dinAuditors[_GI];
        for (uint256 i = 0; i < auditors.length; i++) {
            dinvalidatorStakeContract.decrementActiveRegistration(auditors[i]);
        }
    }

    /// @notice Returns the list of auditors registered for the given GI.
    /// @param _GI GI index to query.
    /// @return Ordered array of auditor addresses in registration order.
    function getDINtaskAuditors(
        uint _GI
    ) public view returns (address[] memory) {
        return dinAuditors[_GI];
    }

    /// @notice Submits a local model CID for the current GI.
    /// @dev Each address may submit at most once per GI. Reverts if the global
    ///      submission cap (MAX_LM_SUBMISSIONS) has been reached.
    /// @param _clientModel IPFS CID of the locally trained model weights, encoded as bytes32.
    /// @param _GI Current GI index.
    function submitLocalModel(
        bytes32 _clientModel,
        uint _GI
    ) public onlyCurrentGI(_GI) {
        if (dintaskcoordinatorContract.GIstate() != GIstates.LMSstarted)
            revert TA_LMSubmissionsNotOpen();
        if (clientHasSubmitted[_GI][msg.sender]) revert TA_AlreadySubmitted();
        if (lmSubmissions[_GI].length >= MAX_LM_SUBMISSIONS)
            revert TA_MaxLMSubmissionsReached();

        uint modelIndex = lmSubmissions[_GI].length;
        clientSubmissionIndex[_GI][msg.sender] = modelIndex;

        lmSubmissions[_GI].push(
            LMSubmission({
                client: msg.sender,
                modelCID: _clientModel,
                evaluated: false,
                approved: false,
                eligible: false,
                finalMedianScore: 0,
                submittedAt: uint40(block.timestamp)
            })
        );
        clientHasSubmitted[_GI][msg.sender] = true;
        emit LocalModelSubmitted(_GI, modelIndex, msg.sender, _clientModel);
    }

    /// @notice Returns all local model submissions for the given GI.
    /// @param _GI GI index to query.
    /// @return Array of LMSubmission structs in submission order.
    function getClientModels(
        uint _GI
    ) public view returns (LMSubmission[] memory) {
        return lmSubmissions[_GI];
    }

    modifier onlyTaskCoordinator() {
        if (msg.sender != address(dintaskcoordinatorContract))
            revert TA_NotTaskCoordinator();
        _;
    }

    // ──────────── internal shuffle helpers ────────────
    function _shuffleAddressArray(address[] memory arr, bytes32 seed) internal pure {
        if (arr.length < 2) return;
        for (uint i = arr.length - 1; i > 0; i--) {
            uint j = uint(
                keccak256(
                    abi.encodePacked(seed, i, arr.length)
                )
            ) % (i + 1);
            (arr[i], arr[j]) = (arr[j], arr[i]);
        }
    }

    function _activeAuditorPool(
        uint _GI
    ) internal view returns (address[] memory activePool) {
        address[] storage registeredPool = dinAuditors[_GI];
        uint len = registeredPool.length;
        // issue #249 finding 2: cache each isValidatorActive result from the
        // counting pass instead of re-querying it in the fill pass below.
        bool[] memory active = new bool[](len);
        uint activeCount;

        for (uint i = 0; i < len; i++) {
            bool isActive = dinvalidatorStakeContract.isValidatorActive(registeredPool[i]);
            active[i] = isActive;
            if (isActive) {
                activeCount++;
            }
        }

        activePool = new address[](activeCount);
        uint ptr;
        for (uint i = 0; i < len; i++) {
            if (active[i]) {
                activePool[ptr++] = registeredPool[i];
            }
        }
    }

    function _shuffleUintArray(uint[] memory arr, bytes32 seed) internal pure {
        for (uint i = arr.length - 1; i > 0; i--) {
            uint j = uint(
                keccak256(
                    abi.encodePacked(seed, i, arr.length)
                )
            ) % (i + 1);
            (arr[i], arr[j]) = (arr[j], arr[i]);
        }
    }

    /// @notice Computes the median of the first `count` entries of `scores`.
    /// @dev Insertion sort — O(n^2), but n is bounded by params.auditorsPerBatch
    ///      (demo: 3, spec target: up to ~10), so this is cheap in practice and
    ///      avoids pulling in a sorting library for a handful of elements.
    ///      Even-length batches median as the integer-divided average of the
    ///      two middle elements, consistent with this contract's existing
    ///      integer-division-for-scores convention.
    /// @param scores Score array; only indices [0, count) are considered.
    /// @param count Number of valid entries in `scores` (may be < scores.length).
    function _medianOf(
        uint256[] memory scores,
        uint256 count
    ) internal pure returns (uint256) {
        if (count == 0) revert TA_EmptyScoreSet();

        for (uint256 i = 1; i < count; i++) {
            uint256 key = scores[i];
            uint256 j = i;
            while (j > 0 && scores[j - 1] > key) {
                scores[j] = scores[j - 1];
                j--;
            }
            scores[j] = key;
        }

        if (count % 2 == 1) {
            return scores[count / 2];
        }
        return (scores[count / 2 - 1] + scores[count / 2]) / 2;
    }

    /// @notice Partitions registered auditors and submitted models into audit batches.
    /// @dev Called by the paired DINTaskCoordinator, which has already locked
    ///      and passed in `seed` (issue #156 H-2) -- anchored at
    ///      DINTaskCoordinator.closeLMsubmissions, before this function could
    ///      possibly run. Rejects a zero seed independently of the coordinator's
    ///      own check (defense-in-depth). Shuffles the fixed per-GI registration
    ///      list (dinAuditors[_GI]); batch layout is derived from the registered
    ///      count so an unstake between lockAuditSeed and this call only forfeits
    ///      the leaver's own seat (issue #243). Returns false is never reached;
    ///      reverts on any failure condition.
    /// @param _GI Current GI index.
    /// @param seed Locked, ungrindable seed from DINTaskCoordinator.auditSeed.
    /// @return True on success.
    function createAuditorsBatches(
        uint _GI,
        bytes32 seed
    ) external onlyTaskCoordinator onlyCurrentGI(_GI) returns (bool) {
        if (dintaskcoordinatorContract.GIstate() != GIstates.AuditSeedLocked)
            revert TA_CannotCreateAuditorsBatches();
        if (seed == bytes32(0)) revert TA_AuditSeedNotLocked();

        // ▸ 1. Shuffle the fixed per-GI registration list (issue #243).
        address[] memory regList = dinAuditors[_GI];
        uint rLen = regList.length;
        if (rLen < params.auditorsPerBatch) revert TA_NotEnoughAuditors();
        // Domain-separated derived seeds, same reasoning as the coordinator's
        // AGG_ADDR/AGG_IDX split -- independent of aggSeed since this derives
        // from the separately-locked auditSeed.
        _shuffleAddressArray(regList, keccak256(abi.encodePacked(seed, "AUD_ADDR")));

        // ▸ 2. Build list of local model indexes (unchanged).
        LMSubmission[] storage lmlist = lmSubmissions[_GI];
        uint[] memory modelIdx = new uint[](lmlist.length);
        for (uint i = 0; i < lmlist.length; i++) modelIdx[i] = i;
        _shuffleUintArray(modelIdx, keccak256(abi.encodePacked(seed, "AUD_IDX")));

        // ▸ 3. Compute batch count from registered count, then cap by active count so
        //      the seat fill below can never exhaust the reserve (issue #243 liveness).
        uint mLen = modelIdx.length;
        uint batchCnt = mLen / params.modelsPerBatch
            + (mLen % params.modelsPerBatch >= params.MIN_MODELS_PER_BATCH ? 1 : 0);
        if (batchCnt * params.auditorsPerBatch > rLen)
            batchCnt = rLen / params.auditorsPerBatch;

        uint activeCount;
        for (uint i = 0; i < rLen;) {
            if (dinvalidatorStakeContract.isValidatorActive(regList[i])) activeCount++;
            unchecked { i++; }
        }
        if (batchCnt * params.auditorsPerBatch > activeCount)
            batchCnt = activeCount / params.auditorsPerBatch;
        if (activeCount < params.auditorsPerBatch) revert TA_NotEnoughAuditors();

        uint vPre = batchCnt * params.auditorsPerBatch;

        // ▸ 4. Position-stable seat fill. Inactive seat-holder at position i is
        //      replaced by the first active reserve entry (positions vPre..rLen-1).
        //      The activeCount cap guarantees resPtr never reaches rLen.
        uint resPtr = vPre;
        for (uint i = 0; i < vPre;) {
            if (!dinvalidatorStakeContract.isValidatorActive(regList[i])) {
                while (resPtr < rLen && !dinvalidatorStakeContract.isValidatorActive(regList[resPtr]))
                    { unchecked { resPtr++; } }
                unchecked { regList[i] = regList[resPtr++]; }
            }
            unchecked { i++; }
        }

        // ▸ 5. Build audit batches from the position-stable validator array.
        uint vPtr;
        uint mPtr;
        for (uint b = 0; b < batchCnt; b++) {
            AuditBatch storage batch = auditBatches[_GI].push();
            batch.batchId = b;

            for (uint256 k = 0; k < params.auditorsPerBatch; k++) {
                batch.auditors.push(regList[vPtr + k]);
                isBatchAuditor[_GI][b][regList[vPtr + k]] = true;
            }

            uint modelsToAssign = params.modelsPerBatch;
            if (modelIdx.length - mPtr < params.modelsPerBatch) {
                modelsToAssign = modelIdx.length - mPtr;
            }

            for (uint256 k = 0; k < modelsToAssign; k++) {
                batch.modelIndexes.push(modelIdx[mPtr + k]);
                isBatchModelIndex[_GI][b][modelIdx[mPtr + k]] = true;
            }

            emit AuditorsBatchAuto(_GI, b);

            vPtr += params.auditorsPerBatch;
            mPtr += modelsToAssign;
        }

        emit AuditorsBatchesCreated(_GI, batchCnt);
        return true;
    }

    /// @notice Returns the number of audit batches created for the given GI.
    /// @param _GI GI index to query.
    /// @return Number of audit batches.
    function AuditorsBatchCount(uint _GI) external view returns (uint) {
        if (_GI > dintaskcoordinatorContract.GI()) revert TA_WrongGI();
        return auditBatches[_GI].length;
    }

    /// @notice Returns the full details of an audit batch.
    /// @param _GI GI index.
    /// @param _batchId Batch index within that GI.
    /// @return batchId Canonical batch identifier.
    /// @return auditors Auditors assigned to this batch.
    /// @return modelIndexes Indexes into lmSubmissions[_GI] assigned to this batch.
    /// @return testDataCID AES-256-GCM(K, rawCID || Sign(ownerSK, rawCID)) — decrypt with K to obtain rawCID.
    function getAuditorsBatch(
        uint _GI,
        uint _batchId
    )
        external
        view
        returns (
            uint batchId,
            address[] memory auditors,
            uint[] memory modelIndexes,
            bytes memory testDataCID
        )
    {
        if (_GI > dintaskcoordinatorContract.GI()) revert TA_WrongGI();
        if (_batchId >= auditBatches[_GI].length) revert TA_BatchDoesNotExist();
        AuditBatch memory batch = auditBatches[_GI][_batchId];
        return (
            batch.batchId,
            batch.auditors,
            batch.modelIndexes,
            batch.testDataCID
        );
    }

    /// @notice Records the encrypted test dataset CID, per-auditor encrypted keys, and
    ///         content commitment for a specific audit batch.
    /// @dev Must be called once per batch before setTestDataAssignedFlag is invoked,
    ///      and only while the coordinator is in AuditorsBatchesCreated
    ///      (TA_CannotAssignTestData otherwise). After AuditTestDataAssigned, a
    ///      batch's test data and commitment change only through the dispute
    ///      route, reassignAuditTestDataset (Discussion #231).
    ///      `encryptedKeys[i]` must correspond to `auditBatches[gi][batchId].auditors[i]`
    ///      (same order createAuditorsBatches populated them in). Each auditor must have
    ///      a registered X25519 encryption key on DinValidatorStake before this call.
    ///      `commitment` = keccak256(abi.encodePacked(gi, batchId, keccak256(K),
    ///      keccak256(plaintext_test_data))) — computed off-chain by the model owner;
    ///      round-bound so stale-data reuse produces a different hash even with identical
    ///      file bytes (task_240826_10 §B).
    /// @param gi Current GI index.
    /// @param batchId Batch index to assign the test dataset to.
    /// @param testDataCID AES-256-GCM(K, rawCID || Sign(ownerSK, rawCID)) — ~125 bytes.
    /// @param encryptedKeys Per-auditor encrypted copies of K, ordered to match auditors[].
    /// @param commitment Round-and-key-bound content commitment for dispute resolution.
    function assignAuditTestDataset(
        uint256 gi,
        uint256 batchId,
        bytes calldata testDataCID,
        bytes[] calldata encryptedKeys,
        bytes32 commitment
    ) external onlyOwner onlyCurrentGI(gi) {
        if (
            dintaskcoordinatorContract.GIstate() !=
            GIstates.AuditorsBatchesCreated
        ) revert TA_CannotAssignTestData();
        AuditBatch storage batch = _batchAt(gi, batchId);
        if (encryptedKeys.length != batch.auditors.length)
            revert TA_EncryptedKeyCountMismatch();
        if (testDataDisputes[gi][batchId].pendingReassignment)
            revert TA_BatchPendingReassignment();

        _storeTestData(gi, batchId, batch, testDataCID, encryptedKeys, commitment);
    }

    /// @dev Shared tail of assignAuditTestDataset / reassignAuditTestDataset.
    function _storeTestData(
        uint256 gi,
        uint256 batchId,
        AuditBatch storage batch,
        bytes calldata testDataCID,
        bytes[] calldata encryptedKeys,
        bytes32 commitment
    ) internal {
        batch.testDataCID = testDataCID;
        for (uint256 i = 0; i < encryptedKeys.length; i++) {
            if (dinvalidatorStakeContract.getEncryptionKey(batch.auditors[i]).length == 0)
                revert TA_AuditorEncryptionKeyNotRegistered();
            encryptedTestDataKey[gi][batchId][batch.auditors[i]] = encryptedKeys[i];
        }
        testDataCommitments[gi][batchId] = commitment;
        emit EncryptedTestDataKeysAssigned(gi, batchId, testDataCID, encryptedKeys.length);
        emit TestDataCommitmentStored(gi, batchId, commitment);
    }

    /// @notice Marks test dataset distribution as complete for the given GI.
    /// @dev Restricted to the paired DINTaskCoordinator. flag must be true,
    ///      and every audit batch of the GI must have a stored test-data
    ///      commitment (written by assignAuditTestDataset), else
    ///      TA_TestDataNotAssigned. One-way: the coordinator then moves to
    ///      AuditTestDataAssigned, so the AuditorsBatchesCreated gate below
    ///      rejects a second call (task_061026_21 Part B).
    /// @param _GI Current GI index.
    /// @param flag Must be true.
    /// @return True on success.
    function setTestDataAssignedFlag(
        uint _GI,
        bool flag
    ) external onlyTaskCoordinator onlyCurrentGI(_GI) returns (bool) {
        if (
            dintaskcoordinatorContract.GIstate() !=
            GIstates.AuditorsBatchesCreated
        ) revert TA_CannotSetTestDataAssignedFlag();
        if (!flag) revert TA_FlagMustBeTrue();
        uint256 n = auditBatches[_GI].length;
        for (uint256 b = 0; b < n; b++) {
            if (testDataCommitments[_GI][b] == bytes32(0))
                revert TA_TestDataNotAssigned();
        }
        return true;
    }

    function _tryFinalizeEligibility(
        uint256 gi,
        uint batchId,
        uint modelIndex
    ) internal {
        if (batchId >= auditBatches[gi].length) revert TA_BatchDoesNotExist();
        AuditBatch storage batch = auditBatches[gi][batchId];

        // Get the submission
        LMSubmission storage submission = lmSubmissions[gi][modelIndex];

        // Skip if already eligible
        if (submission.eligible) {
            return;
        }

        uint yesVotes = 0;
        uint totalVotes = 0;

        // Count votes using `hasAuditedLM` to distinguish "no vote" from "voted false"
        for (uint i = 0; i < batch.auditors.length; i++) {
            address auditor = batch.auditors[i];

            // Only count if the auditor has submitted a vote
            if (hasAuditedLM[gi][batchId][auditor][modelIndex]) {
                totalVotes++;
                if (LMeligibleVote[gi][batchId][auditor][modelIndex]) {
                    yesVotes++;
                }
            }
        }

        // Check if voting quorum is met
        if (totalVotes < params.minEligibilityQuorum) {
            return; // wait for more votes
        }

        // Majority rule: eligible if yesVotes >= minEligibilityQuorum
        bool majorityEligible = yesVotes >= params.minEligibilityQuorum;

        // Finalize the result
        submission.eligible = majorityEligible;

        emit EligibilityFinalized(
            gi,
            batchId,
            modelIndex,
            majorityEligible,
            totalVotes
        );
    }

    /// @notice Phase 1 of commit-then-reveal auditor scoring: lock in a
    ///         hidden (score, vote) pair.
    /// @dev Caller must be the assigned auditor for this batch and model
    ///      index. `commitHash` must equal `keccak256(abi.encode(score, vote,
    ///      salt, msg.sender, gi, batchId, modelIndex))` for the values the
    ///      auditor intends to reveal later. Binding the auditor's own address
    ///      and the (gi, batchId, modelIndex) slot means a peer can't copy this
    ///      hash and later replay this auditor's reveal (issue #192), and an
    ///      auditor can't reuse one commit for another model, batch or GI
    ///      -- the contract cannot and does not validate this at commit time
    ///      (that's the point; nothing about score/vote is visible yet).
    ///      Open only while GIstate == LMSevaluationStarted (the commit
    ///      window); revealing happens in a separate, later-gated phase
    ///      (LMSevaluationRevealStarted) so no auditor can see another's
    ///      revealed score before committing their own.
    /// @param gi Current GI index.
    /// @param batchId Batch index containing this model.
    /// @param modelIndex Index into lmSubmissions[gi] for the model being scored.
    /// @param commitHash keccak256(abi.encode(score, vote, salt, msg.sender, gi, batchId, modelIndex)).
    function commitAuditScore(
        uint256 gi,
        uint batchId,
        uint modelIndex,
        bytes32 commitHash
    ) external onlyAssignedAuditor(gi, batchId, modelIndex) onlyCurrentGI(gi) {
        if (
            dintaskcoordinatorContract.GIstate() !=
            GIstates.LMSevaluationStarted
        ) revert TA_CommitPhaseNotOpen();
        if (!dinvalidatorStakeContract.isValidatorActive(msg.sender)) {
            revert TA_AuditorNotActive();
        }
        if (commitHash == bytes32(0)) revert TA_EmptyCommitHash();
        if (hasCommittedLM[gi][batchId][msg.sender][modelIndex])
            revert TA_AlreadyCommitted();

        auditScoreCommits[gi][batchId][msg.sender][modelIndex] = commitHash;
        hasCommittedLM[gi][batchId][msg.sender][modelIndex] = true;

        emit AuditScoreCommitted(
            gi,
            batchId,
            msg.sender,
            modelIndex,
            commitHash
        );
    }

    /// @notice Phase 2 of commit-then-reveal: reveal the (score, vote, salt)
    ///         behind a prior commitment and have it counted.
    /// @dev Reverts unless the caller committed in this same (gi, batchId,
    ///      modelIndex) and the revealed values hash to that commitment.
    ///      Open only while GIstate == LMSevaluationRevealStarted, strictly
    ///      after the commit window has been closed by the model owner --
    ///      see DINTaskCoordinator.startLMsubmissionsEvaluationReveal.
    ///      An auditor who committed but never reveals simply never sets
    ///      hasAuditedLM, so they are excluded from quorum/median counting
    ///      exactly like a non-participant, and remain slashable via the
    ///      existing slashAuditors() "missed vote" check -- no special-casing
    ///      needed for the non-reveal case.
    /// @param gi Current GI index.
    /// @param batchId Batch index containing this model.
    /// @param modelIndex Index into lmSubmissions[gi] for the model being scored.
    /// @param score Audit score in the range [0, 100] -- must match the committed hash.
    /// @param vote True if the auditor deems the model eligible, false otherwise -- must match the committed hash.
    /// @param salt Arbitrary value chosen at commit time to prevent hash pre-image search.
    function revealAuditScore(
        uint256 gi,
        uint batchId,
        uint modelIndex,
        uint256 score,
        bool vote,
        bytes32 salt
    ) external onlyAssignedAuditor(gi, batchId, modelIndex) onlyCurrentGI(gi) {
        if (
            dintaskcoordinatorContract.GIstate() !=
            GIstates.LMSevaluationRevealStarted
        ) revert TA_RevealPhaseNotOpen();
        if (!dinvalidatorStakeContract.isValidatorActive(msg.sender)) {
            revert TA_AuditorNotActive();
        }
        if (score > 100) revert TA_ScoreOutOfRange();
        if (!hasCommittedLM[gi][batchId][msg.sender][modelIndex])
            revert TA_NoCommitFound();
        if (hasAuditedLM[gi][batchId][msg.sender][modelIndex])
            revert TA_AlreadyVoted();

        bytes32 expectedHash = keccak256(
            abi.encode(score, vote, salt, msg.sender, gi, batchId, modelIndex)
        );
        if (
            expectedHash !=
            auditScoreCommits[gi][batchId][msg.sender][modelIndex]
        ) revert TA_RevealHashMismatch();

        auditScores[gi][batchId][msg.sender][modelIndex] = score;
        LMeligibleVote[gi][batchId][msg.sender][modelIndex] = vote;
        hasAuditedLM[gi][batchId][msg.sender][modelIndex] = true;
        auditorGIWeight[gi][msg.sender]++;
        giTotalAuditWeight[gi]++;

        emit AuditScoreSubmitted(gi, batchId, msg.sender, modelIndex, score);
        emit EligibilityVoted(gi, batchId, modelIndex, msg.sender, vote);

        // Try to finalize eligibility if quorum is met
        _tryFinalizeEligibility(gi, batchId, modelIndex);
    }

    /// @notice Computes final median scores and approval status for all submitted models.
    /// @dev Iterates all batches and models; a model is approved if eligible and its
    ///      median score meets or exceeds passScore. Returns true if at least one
    ///      model was finalised; reverts if GI state is not LMSevaluationRevealStarted
    ///      (i.e. the commit-then-reveal reveal window, task_210726_6 §2a).
    /// @param _GI Current GI index.
    /// @return True if at least one model reached score quorum and was finalised.
    function finalizeEvaluation(
        uint _GI
    ) public onlyTaskCoordinator onlyCurrentGI(_GI) returns (bool) {
        if (
            dintaskcoordinatorContract.GIstate() !=
            GIstates.LMSevaluationRevealStarted
        ) revert TA_CannotFinalizeEvaluation();

        LMSubmission[] storage submissions = lmSubmissions[_GI];

        uint batches = auditBatches[_GI].length;
        uint finalizedCount;

        for (uint b = 0; b < batches; b++) {
            AuditBatch storage batch = auditBatches[_GI][b];
            // issue #249 finding 3: both lengths are loop-invariant per
            // batch; cache instead of re-reading storage on every iteration
            // (modelIndexes.length) or per-model (auditors.length x3).
            uint modelIndexCount = batch.modelIndexes.length;
            uint auditorCount = batch.auditors.length;

            // For each model assigned to this batch
            for (uint m = 0; m < modelIndexCount; m++) {
                uint modelIndex = batch.modelIndexes[m];
                if (modelIndex >= submissions.length) {
                    // Defensive: skip if bad index
                    continue;
                }

                LMSubmission storage sub = submissions[modelIndex];

                // Ensure eligibility is finalized if quorum has been reached
                if (!sub.eligible) {
                    _tryFinalizeEligibility(_GI, b, modelIndex);
                }

                // Collect scores from auditors who actually voted. Bounded by
                // batch.auditors.length (params.auditorsPerBatch, demo: 3,
                // spec: up to 10), so an in-memory sort here is cheap.
                uint256[] memory votedScores = new uint256[](auditorCount);
                address[] memory votedAuditors = new address[](auditorCount);
                uint votes;

                for (uint a = 0; a < auditorCount; a++) {
                    address auditor = batch.auditors[a];
                    if (hasAuditedLM[_GI][b][auditor][modelIndex]) {
                        votedScores[votes] = auditScores[_GI][b][auditor][
                            modelIndex
                        ];
                        votedAuditors[votes] = auditor;
                        votes++;
                    }
                }

                // Only finalize a model's score if score quorum is met
                if (votes >= params.minScoreQuorum) {
                    // MECHANISM_DESIGN.md §6 / task_210726_6 §1c: the canonical
                    // per-model score is the MEDIAN across the auditor batch,
                    // not a mean — a mean lets a single dishonest auditor drag
                    // the score arbitrarily far; a median tolerates < 50%
                    // dishonest auditors (BlockFlow Algorithm 1).
                    // _medianOf sorts votedScores in place, which would break
                    // its index alignment with votedAuditors -- compute the
                    // median first, then re-read each auditor's raw score
                    // from the source-of-truth mapping (not the now-sorted
                    // array) when emitting deviations below.
                    uint256 median = _medianOf(votedScores, votes);

                    bool wasEvaluated = sub.evaluated;
                    sub.finalMedianScore = median;
                    sub.evaluated = true;

                    // Approval requires (i) eligible == true and (ii) median >= passScore
                    sub.approved = (sub.eligible && median >= params.passScore);

                    // Incremental total for settleRewards O(1) snapshot (BL-10).
                    // Guard with wasEvaluated so repeated finalizeEvaluation calls
                    // on the same model don't double-count the score.
                    if (!wasEvaluated && sub.approved) {
                        giTotalApprovedScore[_GI] += median;
                    }

                    finalizedCount++;

                    // §1d: S3 deviation, shadow mode -- computed and emitted
                    // for every auditor who voted on this model, but does not
                    // gate approval or trigger any slashing. See
                    // s3DeviationThreshold's NatSpec.
                    for (uint i = 0; i < votes; i++) {
                        address votedAuditor = votedAuditors[i];
                        uint256 auditorScore = auditScores[_GI][b][
                            votedAuditor
                        ][modelIndex];
                        uint256 deviation = auditorScore > median
                            ? auditorScore - median
                            : median - auditorScore;
                        emit AuditorScoreDeviation(
                            _GI,
                            b,
                            modelIndex,
                            votedAuditor,
                            auditorScore,
                            median,
                            deviation,
                            deviation > s3DeviationThreshold
                        );
                    }
                }
            }
        }

        // Return true if at least one model was finalized
        return finalizedCount > 0;
    }

    /// @notice Slashes auditors who either (S1) failed to vote on at least one
    ///         model in their batch, or (S3) voted on every model but had a
    ///         score deviate beyond s3DeviationThreshold from that model's
    ///         finalMedianScore, when s3SlashingEnabled is true.
    /// @dev Slash amount equals minStake() at call time for both reasons --
    ///      see MECHANISM_DESIGN.md §9 item 2 on the still-open flat-vs-partial
    ///      slash-fraction question, which applies equally to S1 and S3 and is
    ///      out of scope here. S1 takes priority: an auditor who missed a vote
    ///      is slashed once for that (AUD_NO_VOTE) and not re-evaluated for
    ///      S3 in the same batch. An auditor who voted on everything is
    ///      slashed at most once per batch for S3 (AUD_SCORE_DEVIATION), even
    ///      if multiple of their votes deviated. Each slashed auditor emits an
    ///      AuditorSlashed event. Always returns true; individual slash
    ///      failures do not halt the loop.
    /// @param _GI Current GI index.
    /// @return True on completion.
    function slashAuditors(
        uint _GI
    ) external onlyTaskCoordinator onlyCurrentGI(_GI) returns (bool) {
        if (dintaskcoordinatorContract.GIstate() != GIstates.T2AggregationDone)
            revert TA_CannotSlashAuditors();
        uint256 minStakeAmt = dinvalidatorStakeContract.minStake();
        // S1: partial fraction for liveness fault (missed vote); S3: full minStake.
        uint256 s1Amount = (minStakeAmt * s1SlashFractionBps) / 10_000;
        uint batchCount = auditBatches[_GI].length;
        LMSubmission[] storage submissions = lmSubmissions[_GI];

        for (uint b = 0; b < batchCount; b++) {
            AuditBatch storage batch = auditBatches[_GI][b];
            // issue #249 finding 3: both lengths are loop-invariant per
            // batch; cache instead of re-reading storage on every iteration
            // of the loops they bound (modelIndexes.length was re-read up to
            // auditorCount x modelIndexCount times without this).
            uint auditorCount = batch.auditors.length;
            uint modelIndexCount = batch.modelIndexes.length;
            for (uint a = 0; a < auditorCount; a++) {
                address auditor = batch.auditors[a];
                bool missedVote = false;
                bool exceededDeviation = false;

                for (uint m = 0; m < modelIndexCount; m++) {
                    uint modelIndex = batch.modelIndexes[m];
                    if (!hasAuditedLM[_GI][b][auditor][modelIndex]) {
                        missedVote = true;
                        break;
                    }

                    if (
                        s3SlashingEnabled && submissions[modelIndex].evaluated
                    ) {
                        uint256 auditorScore = auditScores[_GI][b][auditor][
                            modelIndex
                        ];
                        uint256 median = submissions[modelIndex]
                            .finalMedianScore;
                        uint256 deviation = auditorScore > median
                            ? auditorScore - median
                            : median - auditorScore;
                        if (deviation > s3DeviationThreshold) {
                            exceededDeviation = true;
                        }
                    }
                }

                if (missedVote) {
                    // S1: partial slash via slashPartial (tracks S5 recidivism).
                    // Skip when rounding reduces s1Amount to 0 — slashPartial
                    // reverts InvalidSlashAmount on zero, bricking the GI.
                    uint256 actualSlashed = s1Amount > 0
                        ? dinvalidatorStakeContract.slashPartial(
                            auditor,
                            s1Amount,
                            "AUD_NO_VOTE",
                            _GI
                        )
                        : 0;
                    emit AuditorSlashed(
                        _GI,
                        b,
                        auditor,
                        "AUD_NO_VOTE",
                        s1Amount,
                        actualSlashed
                    );
                    // No S6 recordNoParticipation here: slashPartial above already
                    // penalises this missed vote (S1, escalating to S5 on repeat).
                    // Also firing S6 on the same event could slash more than
                    // MIN_STAKE in one event (S1/S5 + S6 stacking).
                } else if (exceededDeviation) {
                    // S3: full-severity slash (dishonesty fault, not liveness).
                    uint256 actualSlashed = dinvalidatorStakeContract.slash(
                        auditor,
                        minStakeAmt,
                        "AUD_SCORE_DEVIATION"
                    );
                    emit AuditorSlashed(
                        _GI,
                        b,
                        auditor,
                        "AUD_SCORE_DEVIATION",
                        minStakeAmt,
                        actualSlashed
                    );
                }
            }
        }

        return true;
    }

    /// @notice Returns the indexes of all models approved for aggregation in the given GI.
    /// @dev A model is approved when both eligible == true and finalMedianScore >= passScore.
    /// @param _GI GI index to query.
    /// @return Array of approved model indexes into lmSubmissions[_GI].
    function approvedModelIndexes(
        uint _GI
    ) public view returns (uint[] memory) {
        LMSubmission[] storage list = lmSubmissions[_GI];
        uint count;
        for (uint i = 0; i < list.length; i++) {
            if (list[i].approved) count++;
        }
        uint[] memory out = new uint[](count);
        uint j;
        for (uint i = 0; i < list.length; i++) {
            if (list[i].approved) out[j++] = i;
        }
        return out;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Test-data dispute resolution (task_240826_10 §B)
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Updates the DIN bond required to open a test-data dispute.
    function setDisputeBondAmount(uint256 amount) external onlyOwner {
        disputeBondAmount = amount;
    }

    /// @notice Updates the dispute challenge window in blocks.
    function setDisputeWindowBlocks(uint256 blocks) external onlyOwner {
        disputeWindowBlocks = blocks;
    }

    /// @notice Updates the penalty fraction (basis points of giRewardPool) charged
    ///         to the model owner when a dispute is upheld against them.
    function setDisputePenaltyBps(uint256 bps) external onlyOwner {
        if (bps > 10000) revert TA_InvalidDisputeBond();
        disputePenaltyBps = bps;
    }

    /// @notice Stage 0 — free view check. Returns true if the auditor received no
    ///         encryption key for this batch (empty bytes). An auditor with an empty key
    ///         has grounds for a dispute without posting any bond.
    function isEncryptionKeyEmpty(
        uint256 gi,
        uint256 batchId,
        address auditor
    ) external view returns (bool) {
        return encryptedTestDataKey[gi][batchId][auditor].length == 0;
    }

    /// @notice Opens a test-data dispute for a batch. Only an auditor of that
    ///         batch can open one, and it requires the DIN bond.
    ///         The model owner must then answer with resolveTestDataDispute
    ///         within the challenge window; if the owner stays silent, anyone
    ///         can call closeExpiredDispute and the dispute is upheld.
    /// @dev Issue #205: opening was unrestricted and the bond defaulted to 0,
    ///      so any address could drain giRewardPool through repeated disputes.
    ///      Reverts once the GI's rewards are settled: claims then pay from
    ///      giRewardSnapshot, so a giRewardPool penalty would underfund them.
    /// @param gi GI index.
    /// @param batchId Batch to dispute.
    function openTestDataDispute(
        uint256 gi,
        uint256 batchId
    ) external nonReentrant {
        if (batchId >= auditBatches[gi].length) revert TA_BatchDoesNotExist();
        if (!isBatchAuditor[gi][batchId][msg.sender]) revert TA_NotAssignedAuditor();
        if (giRewardSnapshot[gi].settled) revert TA_RewardsAlreadySettled();
        if (testDataCommitments[gi][batchId] == bytes32(0)) revert TA_NoCommitmentStored();
        DisputeRecord storage d = testDataDisputes[gi][batchId];
        if (d.active) revert TA_DisputeAlreadyActive();
        if (d.pendingReassignment) revert TA_BatchPendingReassignment();

        if (disputeBondAmount > 0) {
            dinToken.safeTransferFrom(msg.sender, address(this), disputeBondAmount);
        }

        uint256 expires = block.number + disputeWindowBlocks;
        testDataDisputes[gi][batchId] = DisputeRecord({
            disputer: msg.sender,
            bond: disputeBondAmount,
            expiresAtBlock: expires,
            active: true,
            pendingReassignment: false
        });

        emit TestDataDisputeOpened(gi, batchId, msg.sender, disputeBondAmount, expires);
    }

    /// @notice The model owner answers an active dispute by revealing K and the
    ///         actual plaintext hash.
    ///         Commitment check: keccak256(abi.encodePacked(gi, batchId, keccak256(K), plaintextHash))
    ///         Match  → dispute false → disputer's bond forfeited (50% burn / 50% treasury).
    ///         Mismatch → dispute upheld → bond returned, owner's giRewardPool[gi] penalised.
    /// @dev Owner-only (issue #205). When anyone could call this, a caller-chosen
    ///      junk K always produced a mismatch, so any address could uphold a
    ///      dispute and burn 25% of the GI reward pool. Only the party holding the
    ///      data can now reveal; a non-matching owner reveal still upholds.
    ///      Trust assumption: the owner judges disputes about their own test data
    ///      (tracked for mainnet in issue #181); the silence rule in
    ///      closeExpiredDispute keeps that from being a free veto.
    /// @param gi GI index.
    /// @param batchId Batch under dispute.
    /// @param K The raw symmetric key the model owner used to encrypt the test data.
    /// @param plaintextHash keccak256 of the actual decrypted test-data bytes.
    function resolveTestDataDispute(
        uint256 gi,
        uint256 batchId,
        bytes calldata K,
        bytes32 plaintextHash
    ) external onlyOwner nonReentrant {
        DisputeRecord storage d = testDataDisputes[gi][batchId];
        if (!d.active) revert TA_NoActiveDispute();
        if (block.number > d.expiresAtBlock) revert TA_DisputeWindowClosed();

        bytes32 reconstructed = keccak256(
            abi.encodePacked(gi, batchId, keccak256(K), plaintextHash)
        );
        bool commitmentMatches = (reconstructed == testDataCommitments[gi][batchId]);

        if (commitmentMatches) {
            // Dispute is false — forfeited bond: 50% burn, 50% platform treasury.
            uint256 bond = d.bond;
            d.active = false;
            _burnAndForward(bond);
            emit TestDataDisputeResolvedFalse(gi, batchId, d.disputer, bond);
        } else {
            _upholdTestDataDispute(gi, batchId, d);
        }
    }

    /// @notice Closes a dispute the model owner didn't answer within the
    ///         challenge window. The dispute is upheld: bond returned to the
    ///         disputer, owner's giRewardPool[gi] penalised, batch flagged for
    ///         reassignment. Callable by anyone once the window has elapsed.
    /// @dev Issue #205: silence counts against the party who holds the data.
    ///      Before, an unanswered dispute forfeited the disputer's bond, which
    ///      combined with the open resolve made the owner's silence costless.
    function closeExpiredDispute(uint256 gi, uint256 batchId) external nonReentrant {
        DisputeRecord storage d = testDataDisputes[gi][batchId];
        if (!d.active) revert TA_NoActiveDispute();
        if (block.number <= d.expiresAtBlock) revert TA_DisputeWindowClosed();

        emit DisputeExpired(gi, batchId);
        _upholdTestDataDispute(gi, batchId, d);
    }

    /// @dev Upheld test-data dispute: return the bond, penalise the owner's GI
    ///      reward pool by disputePenaltyBps, and block the batch until
    ///      reassignAuditTestDataset. No penalty if the GI settled while the
    ///      dispute was open: settleRewards has already split giRewardPool
    ///      into giRewardSnapshot, which claims pay from.
    function _upholdTestDataDispute(uint256 gi, uint256 batchId, DisputeRecord storage d) internal {
        uint256 bond = d.bond;
        address disputer = d.disputer;
        d.active = false;
        d.pendingReassignment = true;

        if (bond > 0) {
            dinToken.safeTransfer(disputer, bond);
        }

        uint256 penalty = giRewardSnapshot[gi].settled
            ? 0
            : (giRewardPool[gi] * disputePenaltyBps) / 10000;
        if (penalty > 0 && giRewardPool[gi] >= penalty) {
            giRewardPool[gi] -= penalty;
            _burnAndForward(penalty);
        }

        emit TestDataDisputeUpheld(gi, batchId, disputer, bond, penalty);
        emit BatchPendingReassignment(gi, batchId);
    }

    /// @notice Re-assigns test data for a batch after the model owner lost a dispute.
    ///         Clears the pendingReassignment flag so the batch can proceed.
    ///         Same validation as assignAuditTestDataset; a fresh K and commitment are required.
    /// @param gi GI index.
    /// @param batchId Batch to reassign.
    /// @param newTestDataCID New AES-256-GCM(K_new, rawCID_new || Sign(ownerSK, rawCID_new)).
    /// @param newEncryptedKeys New per-auditor encrypted copies of K_new.
    /// @param newCommitment New keccak256(gi, batchId, keccak256(K_new), keccak256(plaintext_new)).
    function reassignAuditTestDataset(
        uint256 gi,
        uint256 batchId,
        bytes calldata newTestDataCID,
        bytes[] calldata newEncryptedKeys,
        bytes32 newCommitment
    ) external onlyOwner onlyCurrentGI(gi) {
        AuditBatch storage batch = _batchAt(gi, batchId);
        if (!testDataDisputes[gi][batchId].pendingReassignment) revert TA_NoActiveDispute();
        if (newEncryptedKeys.length != batch.auditors.length)
            revert TA_EncryptedKeyCountMismatch();

        testDataDisputes[gi][batchId].pendingReassignment = false;

        _storeTestData(gi, batchId, batch, newTestDataCID, newEncryptedKeys, newCommitment);
    }
}
