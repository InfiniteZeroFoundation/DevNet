#!/usr/bin/env python3
"""Community automation for DevNet: first-time welcomes, a weekly maintainer
digest and a monthly impact snapshot.

Uses only the standard library and the `gh` CLI that ships on GitHub-hosted
runners (authenticated through the GH_TOKEN environment variable). It never
checks out or runs code from a pull request, so it is safe to call from
`pull_request_target`.

Usage:
  community_report.py welcome --kind issue|pr --number N --author LOGIN --association ASSOC
  community_report.py digest  [--dry-run]
  community_report.py impact  [--dry-run]

`--dry-run` prints the Markdown instead of writing to GitHub.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import subprocess
import sys

REPO = os.environ.get("GITHUB_REPOSITORY", "InfiniteZeroFoundation/DevNet")
DIGEST_TITLE = "Maintainer digest (updated weekly by automation)"
IMPACT_TITLE = "Impact snapshot (updated monthly by automation)"
AUTOMATION_LABEL = "automation"
REVIEW_WAIT_DAYS = 3
TRIAGE_WINDOW_DAYS = 7
BOT_SUFFIX = "[bot]"
TEAM_ASSOCIATIONS = {"OWNER", "MEMBER", "COLLABORATOR"}

GFI_URL = (
    f"https://github.com/{REPO}/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22"
)
CONTRIBUTING_URL = f"https://github.com/{REPO}/blob/develop/Developer/CONTRIBUTING.md"
SETUP_URL = f"https://github.com/{REPO}/blob/develop/Developer/DEVELOPMENT_SETUP.md"
TELEGRAM_URL = "https://t.me/+h46VS3AnO384ZGI8"
DISCUSSIONS_URL = f"https://github.com/{REPO}/discussions"


# --------------------------------------------------------------------------- gh


def gh(*args: str, paginate: bool = False) -> list | dict:
    """Call `gh api` and return parsed JSON. With paginate, flatten pages."""
    cmd = ["gh", "api", "-H", "Accept: application/vnd.github+json"]
    if paginate:
        cmd += ["--paginate", "--slurp"]
    cmd += list(args)
    out = subprocess.run(cmd, check=True, capture_output=True, text=True).stdout
    data = json.loads(out) if out.strip() else []
    if paginate:
        flat: list = []
        for page in data:
            if isinstance(page, list):
                flat.extend(page)
            elif isinstance(page, dict) and "items" in page:
                flat.extend(page["items"])
        return flat
    return data


def gh_write(method: str, path: str, fields: dict) -> dict:
    cmd = ["gh", "api", "-X", method, path, "--input", "-"]
    out = subprocess.run(
        cmd, check=True, capture_output=True, text=True, input=json.dumps(fields)
    ).stdout
    return json.loads(out) if out.strip() else {}


def now() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


def parse_ts(value: str) -> dt.datetime:
    return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))


def is_bot(login: str) -> bool:
    return login.endswith(BOT_SUFFIX)


def summary(markdown: str) -> None:
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with open(path, "a", encoding="utf-8") as fh:
            fh.write(markdown + "\n")


def upsert_issue(title: str, body: str, dry_run: bool) -> None:
    """Create the tracking issue once, then edit its body (edits don't notify)."""
    if dry_run:
        print(body)
        return
    existing = [
        i
        for i in gh(f"repos/{REPO}/issues?state=open&labels={AUTOMATION_LABEL}&per_page=100", paginate=True)
        if i.get("title") == title and "pull_request" not in i
    ]
    if existing:
        gh_write("PATCH", f"repos/{REPO}/issues/{existing[0]['number']}", {"body": body})
        print(f"updated #{existing[0]['number']}")
    else:
        try:
            gh_write("POST", f"repos/{REPO}/labels", {"name": AUTOMATION_LABEL, "color": "ededed",
                                                      "description": "Maintained by a workflow"})
        except subprocess.CalledProcessError:
            pass  # label already exists
        created = gh_write("POST", f"repos/{REPO}/issues",
                           {"title": title, "body": body, "labels": [AUTOMATION_LABEL]})
        print(f"created #{created.get('number')}")


# ----------------------------------------------------------------------- welcome


def has_earlier_item(kind: str, author: str, number: int) -> bool:
    """True if `author` already opened a lower-numbered issue (or PR) of this kind.

    Only lower numbers count. Two items opened before either job has run would
    otherwise each see the other as history, and both welcomes would be skipped.
    """
    items = gh(f"repos/{REPO}/issues?state=all&creator={author}&per_page=100", paginate=True)
    return any(
        ("pull_request" in i) == (kind == "pr") and i["number"] < number
        for i in items
    )


def welcome(kind: str, number: int, author: str, association: str) -> int:
    if is_bot(author):
        return 0
    # A brand-new author can be reported as NONE as well as FIRST_TIME_CONTRIBUTOR,
    # for pull requests too, so the history check below decides whether they are new.
    if association not in {"NONE", "FIRST_TIME_CONTRIBUTOR", "FIRST_TIMER"}:
        print(f"{author} is {association}, not a newcomer; no welcome")
        return 0
    if has_earlier_item(kind, author, number):
        print(f"{author} is not a first-time {kind} author; no welcome")
        return 0

    if kind == "pr":
        body = (
            f"Thanks for your first pull request to InfiniteZero, @{author}! 🎉\n\n"
            "A maintainer who didn't write this change will review it "
            "(we follow a two-person rule, see `Developer/MAINTAINING.md`). While you wait:\n\n"
            "- Make sure the PR targets `develop` and says `Closes #N` or `Part of #N`.\n"
            "- `CI OK` must be green. To reproduce the checks locally, see the "
            f"[development setup]({SETUP_URL}).\n"
            f"- Questions are welcome in [Telegram]({TELEGRAM_URL}) or [Discussions]({DISCUSSIONS_URL}).\n\n"
            "Every merged contributor is credited in our impact reporting to funders. Welcome aboard."
        )
    else:
        body = (
            f"Thanks for opening your first issue here, @{author}! 👋\n\n"
            "A maintainer will triage it, usually within a week. If you'd like to work on it yourself, "
            "say so in a comment. Good places to start:\n\n"
            f"- [Good first issues]({GFI_URL})\n"
            f"- [Contributing guide]({CONTRIBUTING_URL})\n"
            f"- [Telegram]({TELEGRAM_URL}) for quick questions\n\n"
            "Please report security problems privately, as described in our security policy, not in public issues."
        )
    gh_write("POST", f"repos/{REPO}/issues/{number}/comments", {"body": body})
    print(f"welcomed {author} on #{number}")
    return 0


# ------------------------------------------------------------------------ digest


def digest(dry_run: bool) -> int:
    t = now()
    prs = gh(f"repos/{REPO}/pulls?state=open&per_page=100", paginate=True)
    waiting = []
    for pr in prs:
        if pr.get("draft"):
            continue
        age = (t - parse_ts(pr["created_at"])).days
        if age < REVIEW_WAIT_DAYS:
            continue
        reviews = gh(f"repos/{REPO}/pulls/{pr['number']}/reviews?per_page=100", paginate=True)
        reviewed = any(r["user"]["login"] != pr["user"]["login"] for r in reviews if r.get("user"))
        if not reviewed:
            waiting.append((age, pr))
    waiting.sort(key=lambda x: -x[0])

    since = (t - dt.timedelta(days=TRIAGE_WINDOW_DAYS * 4)).strftime("%Y-%m-%dT%H:%M:%SZ")
    issues = [
        i for i in gh(f"repos/{REPO}/issues?state=open&since={since}&per_page=100", paginate=True)
        if "pull_request" not in i and AUTOMATION_LABEL not in {lb["name"] for lb in i["labels"]}
    ]
    untriaged = []
    for i in issues:
        if (t - parse_ts(i["created_at"])).days > TRIAGE_WINDOW_DAYS * 4:
            continue
        no_labels = not i["labels"]
        # Maintainers' own planning issues don't need a reply; outside authors do.
        replied = i.get("author_association") in TEAM_ASSOCIATIONS
        if not replied and i["comments"]:
            comments = gh(f"repos/{REPO}/issues/{i['number']}/comments?per_page=100", paginate=True)
            replied = any(
                c["user"]["login"] != i["user"]["login"] and not is_bot(c["user"]["login"]) for c in comments
            )
        if no_labels or not replied:
            untriaged.append((i, no_labels, replied))

    gfi = [
        i for i in gh(f"repos/{REPO}/issues?state=open&labels=good%20first%20issue&per_page=100", paginate=True)
        if "pull_request" not in i
    ]
    gfi_free = [i for i in gfi if not i.get("assignees")]

    lines = [
        f"_Last updated {t:%Y-%m-%d %H:%M} UTC by the `community` workflow. "
        "This body is rewritten each week; comment below if something here is wrong._",
        "",
        f"## Pull requests waiting for a first review ({len(waiting)})",
        f"Open, not draft, older than {REVIEW_WAIT_DAYS} days, with no review from anyone but the author.",
        "",
    ]
    lines += [f"- #{pr['number']} {pr['title']} (@{pr['user']['login']}, {age} days)" for age, pr in waiting] or ["- None 🎉"]
    lines += [
        "",
        f"## Recent issues that need triage ({len(untriaged)})",
        f"Opened in the last {TRIAGE_WINDOW_DAYS * 4} days with no label, or opened by someone outside the team "
        "with no reply yet.",
        "",
    ]
    for i, no_labels, replied in untriaged:
        why = ", ".join(x for x in ("no label" if no_labels else "", "no reply" if not replied else "") if x)
        lines.append(f"- #{i['number']} {i['title']} ({why})")
    if not untriaged:
        lines.append("- None 🎉")
    lines += [
        "",
        "## Contributor on-ramp",
        f"- Open good first issues: **{len(gfi)}**, of which **{len(gfi_free)}** are unassigned.",
    ]
    if len(gfi_free) < 5:
        lines.append("- ⚠️ Fewer than 5 unassigned good first issues. New contributors need a few to choose from; consider labelling more.")
    body = "\n".join(lines)
    summary(body)
    upsert_issue(DIGEST_TITLE, body, dry_run)
    return 0


# ------------------------------------------------------------------------ impact


def impact(dry_run: bool) -> int:
    t = now()
    repo = gh(f"repos/{REPO}")
    since90 = (t - dt.timedelta(days=90)).strftime("%Y-%m-%dT%H:%M:%SZ")
    default = repo["default_branch"]
    commits90 = gh(f"repos/{REPO}/commits?sha={default}&since={since90}&per_page=100", paginate=True)

    closed = gh(f"repos/{REPO}/pulls?state=closed&base={default}&per_page=100", paginate=True)
    merged = [p for p in closed if p.get("merged_at")]
    merged90 = [p for p in merged if parse_ts(p["merged_at"]) >= t - dt.timedelta(days=90)]
    authors = {p["user"]["login"] for p in merged if p.get("user") and not is_bot(p["user"]["login"])}
    authors90 = {p["user"]["login"] for p in merged90 if p.get("user") and not is_bot(p["user"]["login"])}
    first_merge: dict[str, dt.datetime] = {}
    for p in merged:
        login = p["user"]["login"]
        ts = parse_ts(p["merged_at"])
        if login not in first_merge or ts < first_merge[login]:
            first_merge[login] = ts
    new90 = sorted(a for a, ts in first_merge.items() if ts >= t - dt.timedelta(days=90) and not is_bot(a))

    releases = gh(f"repos/{REPO}/releases?per_page=100", paginate=True)
    latest = releases[0]["tag_name"] if releases else "none"

    rows = [
        ("Stars", repo["stargazers_count"]),
        ("Forks", repo["forks_count"]),
        ("Open issues and PRs", repo["open_issues_count"]),
        (f"Commits to `{default}`, last 90 days", len(commits90)),
        (f"PRs merged into `{default}`, all time", len(merged)),
        (f"PRs merged into `{default}`, last 90 days", len(merged90)),
        ("People with merged PRs, all time", len(authors)),
        ("People with merged PRs, last 90 days", len(authors90)),
        ("People whose first merged PR was in the last 90 days", len(new90)),
        ("Latest release", latest),
    ]
    lines = [
        f"_Snapshot taken {t:%Y-%m-%d} UTC by the `impact-snapshot` workflow, from the GitHub API. "
        "Use these figures when refreshing `IMPACT.md` (quarterly) and in grant applications; "
        "this body is rewritten each month._",
        "",
        "| Measure | Value |",
        "| :--- | ---: |",
    ]
    lines += [f"| {k} | {v} |" for k, v in rows]
    body = "\n".join(lines)
    summary(body)
    upsert_issue(IMPACT_TITLE, body, dry_run)
    return 0


# -------------------------------------------------------------------------- main


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    w = sub.add_parser("welcome")
    w.add_argument("--kind", choices=["issue", "pr"], required=True)
    w.add_argument("--number", type=int, required=True)
    w.add_argument("--author", required=True)
    w.add_argument("--association", required=True)
    for name in ("digest", "impact"):
        p = sub.add_parser(name)
        p.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    if a.cmd == "welcome":
        return welcome(a.kind, a.number, a.author, a.association)
    if a.cmd == "digest":
        return digest(a.dry_run)
    return impact(a.dry_run)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
