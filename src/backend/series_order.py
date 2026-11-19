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
