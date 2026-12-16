"""`model-owner lms-evaluation show`: per-model Committed / Revealed counts.

Scoring is commit-then-reveal. During LMSevaluationStarted every submission's
`Evaluated` flag is still False (finalizeEvaluation() sets it after the reveal
phase), so the submissions table also shows, for each model, how many of its
batch's auditors have committed (`hasCommittedLM`) and revealed
(`hasAuditedLM`) a score, as "k/n".
"""
from types import SimpleNamespace

import pytest

from dincli.cli.context import DinContext
from dincli.cli.modelownerd import lms_evaluation
from dincli.sdk.state import GIState
from tests._cli_fakes import FakeContract, FakeCtxObj

GI = 1
A1, A2, A3, A4 = (f"0x{n:040x}" for n in range(1, 5))

# Two batches: batch 0 = auditors A1-A3 over models 0 and 1;
# batch 1 = auditor A4 over model 2. Model 3 is in no batch.
BATCHES = {
    0: (0, [A1, A2, A3], [0, 1], b""),
    1: (1, [A4], [2], b""),
}

# (batchId, auditor, modelIndex) entries that are True.
COMMITTED = {(0, A1, 0), (0, A2, 0), (0, A1, 1), (0, A2, 1), (0, A3, 1), (1, A4, 2)}
REVEALED = {(0, A1, 1), (0, A2, 1)}


def _submission(client):
    # client, modelCID, submittedAt, eligible, evaluated, approved, finalAvg
    return (client, bytes(32), 0, True, False, False, 0)


def _auditor_contract():
    return FakeContract(
        "0xA0D",
        getClientModels=lambda gi: [_submission(f"0xC{i}") for i in range(4)],
        AuditorsBatchCount=lambda gi: len(BATCHES),
        getAuditorsBatch=lambda gi, b: BATCHES[b],
        hasCommittedLM=lambda gi, b, a, m: (b, a, m) in COMMITTED,
        hasAuditedLM=lambda gi, b, a, m: (b, a, m) in REVEALED,
        LMeligibleVote=lambda gi, b, a, m: False,
        auditScores=lambda gi, b, a, m: 0,
    )


class _Console:
    def __init__(self):
        self.printed = []

    def print(self, *args, **kwargs):
        self.printed.extend(args)


class _CtxObj(FakeCtxObj):
    validate_GIstate_LTE_given_GIstate = DinContext.validate_GIstate_LTE_given_GIstate

    def __init__(self, **kwargs):
        super().__init__(**kwargs)
        self.console = _Console()

    # Read-only banner, wallet-free (#417); kept beside the inherited
    # get_en_w3_account_console so the test holds before and after #418.
    def get_en_w3_console(self, model_id=None):
        return "local", self.w3, self.console


def _table_columns(ctx_obj, title_prefix):
    tables = [
        t for t in ctx_obj.console.printed
        if getattr(t, "title", "") and str(t.title).startswith(title_prefix)
    ]
    assert len(tables) == 1, [getattr(t, "title", t) for t in ctx_obj.console.printed]
    return {str(col.header): list(col._cells) for col in tables[0].columns}


@pytest.fixture
def ctx():
    coordinator = FakeContract(
        "0xC00", GI=GI, GIstate=int(GIState.LMSevaluationStarted)
    )
    return SimpleNamespace(obj=_CtxObj(coordinator=coordinator, auditor=_auditor_contract()))


def test_submissions_table_shows_committed_and_revealed_counts(ctx):
    lms_evaluation.show(ctx, model_id=0, auditors=False, gi=None, models=False)

    cols = _table_columns(ctx.obj, "LM Submissions for GI")
    assert cols["Model Index"] == ["0", "1", "2", "3"]
    assert cols["Committed"] == ["2/3", "3/3", "1/1", "—"]
    assert cols["Revealed"] == ["0/3", "2/3", "0/1", "—"]
    # Evaluated stays False in the commit phase; the counts are the progress signal.
    assert cols["Evaluated"] == ["False"] * 4


def test_counts_do_not_need_auditors_or_models_flags(ctx):
    """Batches are read even without --auditors/--models, so the counts are
    always filled in, and no per-auditor or per-model tables are printed."""
    lms_evaluation.show(ctx, model_id=0, auditors=False, gi=None, models=False)
    titles = [str(getattr(t, "title", "")) for t in ctx.obj.console.printed]
    assert not any(t.startswith(("Assigned LM", "Evaluations for Model")) for t in titles)


def test_existing_auditor_and_model_views_are_unchanged(ctx):
    lms_evaluation.show(ctx, model_id=0, auditors=True, gi=None, models=True)
    titles = [str(getattr(t, "title", "")) for t in ctx.obj.console.printed]
    assert sum(t.startswith("Assigned LM Submissions") for t in titles) == 4
    assert sum(t.startswith("Evaluations for Model") for t in titles) == 4


def test_commit_reveal_counts_helper():
    contract = _auditor_contract()
    assert lms_evaluation._commit_reveal_counts(contract, GI, 0, [A1, A2, A3], 1) == (3, 2, 3)
    assert lms_evaluation._commit_reveal_counts(contract, GI, 0, [], 0) == (0, 0, 0)


def test_format_counts():
    assert lms_evaluation._format_counts((2, 1, 3)) == ("2/3", "1/3")
    assert lms_evaluation._format_counts(None) == ("—", "—")
