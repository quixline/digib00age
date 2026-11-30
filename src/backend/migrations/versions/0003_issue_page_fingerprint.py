"""Add issues.page_fingerprint (v2.8 Item 4).

What matches a file on a device to an issue. Left empty here: the next scan
fills it in. Its index is made by database.py with the others.

Guarded: a fresh install is built from the current models and already has it.
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0003_issue_page_fingerprint"
down_revision: Union[str, None] = "0002_drop_unused_issue_column"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    columns = {
        row[1] for row in op.get_bind().execute(sa.text("PRAGMA table_info(issues)"))
    }
    if "page_fingerprint" not in columns:
        op.add_column("issues", sa.Column("page_fingerprint", sa.Text(), nullable=True))


def downgrade() -> None:
    raise NotImplementedError("No downgrade — restore from a DB backup instead.")
