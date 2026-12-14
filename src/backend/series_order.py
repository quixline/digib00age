"""
series_order.py — reading order within a series, and the "up next" rule.

"Up next" is derived on demand from the existing per-issue read states; nothing
is stored. A series counts as being read through (the web Reading filter) when
one of its issues is mid-read, or when the reader has finished at least one issue
and a later issue in the library is still unread — see dev/docs/DECISIONS.md.
"""

from __future__ import annotations

from typing import Iterable, Mapping


def issue_order_key(issue) -> tuple:
    """Reading order inside one series: numeric issue numbers by value, then
    non-numeric ones (Annual, ½…), then issues with no number, each tie-broken
    by id. Identical to the key GET /issue/{id} uses to find next_issue_id
    (library.py _find_adjacent_issue), so "up next" agrees with the reader's
    own "next issue" prompt."""
    if issue.number is None:
        return (2, 0, issue.id)
    try:
        return (0, float(issue.number), issue.id)
    except (ValueError, TypeError):
        return (1, 0, issue.id)


def compute_up_next(issues: Iterable, status_by_issue_id: Mapping[int, str]) -> int | None:
    """Id of the first unread issue that comes after the furthest-along issue
    the reader has finished, or None.

    `issues` must be one series' non-missing issues (any order);
    `status_by_issue_id` maps issue id -> "unread"/"reading"/"read" (a missing
    entry means unread, since the scanner may not have made a progress row yet).

    - Nothing read yet -> None (an untouched series isn't "being read").
    - Only the last issue(s) read -> None (nothing left after the frontier).
    - An in-progress ("reading") issue after the frontier is skipped over here;
      it already puts the series in Reading through reading_count.
    """
    ordered = sorted(issues, key=issue_order_key)
    frontier = -1
    for idx, issue in enumerate(ordered):
        if status_by_issue_id.get(issue.id, "unread") == "read":
            frontier = idx
    if frontier < 0:
        return None
    for issue in ordered[frontier + 1:]:
        if status_by_issue_id.get(issue.id, "unread") == "unread":
            return issue.id
    return None


def series_status_flags(*, issue_count: int, unread_count: int, read_count: int,
                        reading_count: int, up_next_issue_id: int | None) -> dict[str, bool]:
    """Which of the sidebar's Unread / Reading / Read lists a series card belongs
    to. The ONE place this rule lives: GET /library returns these flags on every
    card and the web app and the Flutter app both filter on them, so the clients
    can't drift apart (they used to each carry their own copy of the rule — the
    tablet's Read list had already drifted from the web's, and its Reading list
    missed the up-next rule). See dev/docs/SPEC.md section 20.2.

    - Unread  -> every issue unread (a series with any progress no longer reads
                 as untouched).
    - Reading -> an issue is part-read, OR an issue is finished and a later one
                 is unread (up_next_issue_id).
    - Read    -> at least one issue read.
    """
    return {
        "match_unread": unread_count == issue_count,
        "match_reading": reading_count > 0 or up_next_issue_id is not None,
        "match_read": read_count > 0,
    }


def series_progress_percent(issues, status_by_issue_id, page_by_issue_id) -> int:
    """How far through a card's issues the reader is, 0 to 100, for its cover's
    bar. A read issue counts as one; a part-read one as the share of its pages
    reached. Anything started shows at least 1, and only all-read shows 100.
    Decided here so the three apps can't work it out differently."""
    done = 0.0
    finished = 0
    for issue in issues:
        status = status_by_issue_id.get(issue.id, "unread")
        if status == "read":
            done += 1
            finished += 1
        elif status == "reading" and issue.page_count:
            done += min(page_by_issue_id.get(issue.id, 0) / issue.page_count, 1)
    if not done:
        return 0
    if finished == len(issues):
        return 100
    return min(99, max(1, round(done / len(issues) * 100)))
