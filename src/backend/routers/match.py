"""
digib00age — Match Router (v2.8 Item 4)
POST /api/match   Which issues a device's files are, by the fingerprint of their
                  pages, and what the server says about them and about issues
                  already known by id. Changes nothing.
"""

from __future__ import annotations

from datetime import timezone

from fastapi import APIRouter, Depends
from pydantic import BaseModel, model_validator
from sqlalchemy import func, or_
from sqlalchemy.orm import Session, joinedload

from backend.database import get_db
from backend.models import Issue

router = APIRouter(tags=["match"])

MAX_ITEMS = 500


class MatchRequest(BaseModel):
    fingerprints: list[str] = []
    issue_ids: list[int] = []

    @model_validator(mode="after")
    def not_too_many(self):
        if len(self.fingerprints) + len(self.issue_ids) > MAX_ITEMS:
            raise ValueError(f"at most {MAX_ITEMS} fingerprints and ids together")
        return self


def _details(issue: Issue) -> dict:
    progress = issue.progress
    read_at = progress.last_read_at if progress else None
    if read_at is not None and read_at.tzinfo is None:
        # Stored in UTC; without saying so, a client reads it as its own time.
        read_at = read_at.replace(tzinfo=timezone.utc)
    return {
        "issue_id": issue.id,
        "series": issue.series,
        "number": issue.number,
        "title": issue.title,
        "publisher": issue.publisher,
        "year": issue.year,
        "page_count": issue.page_count,
        "favorites": issue.favorites,
        "personal_rating": issue.personal_rating,
        "queued_for_reading": issue.queued_for_reading,
        "flagged_for_review": issue.flagged_for_review,
        "read_status": progress.status if progress else "unread",
        "current_page": progress.current_page if progress else 0,
        "last_read_at": read_at.isoformat() if read_at else None,
    }


def _complete(db: Session) -> bool:
    """False while any CBZ or CBR on disk is still to be fingerprinted: until
    then a file with no match may yet have one."""
    path = func.lower(Issue.file_path)
    waiting = (
        db.query(Issue.id)
        .filter(Issue.missing == False)  # noqa: E712
        .filter(Issue.page_fingerprint.is_(None))
        .filter(or_(path.like("%.cbz"), path.like("%.cbr")))
        .first()
    )
    return waiting is None


@router.post("/match")
def match(body: MatchRequest, db: Session = Depends(get_db)):
    files: dict[str, int] = {}
    wanted = {f for f in body.fingerprints if f}
    if wanted:
        rows = (
            db.query(Issue.page_fingerprint, Issue.id)
            .filter(Issue.page_fingerprint.in_(wanted))
            .filter(Issue.missing == False)  # noqa: E712
            .order_by(Issue.id)
        )
        for fingerprint, issue_id in rows:
            files.setdefault(fingerprint, issue_id)

    ids = set(body.issue_ids) | set(files.values())
    issues = (
        db.query(Issue)
        .options(joinedload(Issue.progress))
        .filter(Issue.id.in_(ids))
        .order_by(Issue.id)
        .all()
    ) if ids else []

    return {
        "files": files,
        "issues": [_details(issue) for issue in issues],
        "complete": _complete(db),
    }
