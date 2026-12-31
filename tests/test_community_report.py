"""Tests for the welcome logic in .github/scripts/community_report.py.

The script runs from `pull_request_target` and `issues` workflows with a write
token. These tests pin down who gets a first-time welcome, using fake `gh`
calls so nothing touches GitHub.
"""
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / ".github" / "scripts" / "community_report.py"


def _load():
    spec = spec_from_file_location("community_report_under_test", SCRIPT)
    module = module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


cr = _load()


def _issue(number):
    return {"number": number}


def _pr(number):
    return {"number": number, "pull_request": {"url": f"https://example.test/pulls/{number}"}}


class Posted(list):
    """Comments the script wrote, plus a way to set the author's history."""

    def __init__(self, monkeypatch):
        super().__init__()
        self._monkeypatch = monkeypatch
        self.set_history([])

    def set_history(self, items):
        # The script asks the issues API for everything the author created, PRs included.
        self._monkeypatch.setattr(cr, "gh", lambda *args, **kwargs: list(items))


@pytest.fixture
def posted(monkeypatch):
    comments = Posted(monkeypatch)
    monkeypatch.setattr(cr, "gh_write", lambda method, path, fields: comments.append((method, path, fields)) or {})
    return comments


def test_first_issue_is_welcomed(posted):
    posted.set_history([_issue(10)])
    assert cr.welcome("issue", 10, "newbie", "NONE") == 0
    assert len(posted) == 1
    assert posted[0][1].endswith("/issues/10/comments")


def test_two_issues_opened_together_welcome_the_first_only(posted):
    # Both are open before either job runs, so each run sees both issues.
    both = [_issue(10), _issue(11)]
    posted.set_history(both)
    cr.welcome("issue", 10, "newbie", "NONE")
    cr.welcome("issue", 11, "newbie", "NONE")
    assert [c[1] for c in posted] == ["repos/" + cr.REPO + "/issues/10/comments"]


def test_later_items_do_not_count_as_history(posted):
    posted.set_history([_issue(11), _issue(12)])
    cr.welcome("issue", 11, "newbie", "NONE")
    assert len(posted) == 1


def test_first_pr_with_association_none_is_welcomed(posted):
    posted.set_history([_pr(20)])
    cr.welcome("pr", 20, "newbie", "NONE")
    assert len(posted) == 1
    assert "first pull request" in posted[0][2]["body"]


def test_first_time_contributor_pr_is_still_welcomed(posted):
    posted.set_history([_pr(20)])
    cr.welcome("pr", 20, "newbie", "FIRST_TIME_CONTRIBUTOR")
    assert len(posted) == 1


def test_pr_with_an_earlier_pr_is_not_welcomed(posted):
    posted.set_history([_pr(18), _pr(20)])
    cr.welcome("pr", 20, "returning", "NONE")
    assert posted == []


def test_an_earlier_issue_does_not_stop_the_first_pr_welcome(posted):
    posted.set_history([_issue(5), _pr(6)])
    cr.welcome("pr", 6, "newbie", "NONE")
    assert len(posted) == 1


def test_an_earlier_pr_does_not_stop_the_first_issue_welcome(posted):
    posted.set_history([_pr(5), _issue(6)])
    cr.welcome("issue", 6, "newbie", "NONE")
    assert len(posted) == 1


@pytest.mark.parametrize("association", ["OWNER", "MEMBER", "COLLABORATOR", "CONTRIBUTOR"])
def test_team_and_returning_contributors_are_not_welcomed(posted, association):
    posted.set_history([_pr(20)])
    cr.welcome("pr", 20, "someone", association)
    assert posted == []


def test_bots_are_not_welcomed(posted):
    posted.set_history([_pr(20)])
    cr.welcome("pr", 20, "dependabot[bot]", "NONE")
    assert posted == []
