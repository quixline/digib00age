"""Drop an unused column from issues.

The app no longer reads or writes it. It was NOT NULL with no database-side
default, so leaving it on an existing install would make every new insert fail.
Guarded: a fresh install is built from the current models and never has it.
"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

# revision identifiers, used by Alembic.
revision: str = "0002_drop_unused_issue_column"
down_revision: Union[str, None] = "0001_baseline"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    columns = {
        row[1] for row in op.get_bind().execute(sa.text("PRAGMA table_info(issues)"))
    }
    if "manga" in columns:
        op.drop_column("issues", "manga")


def downgrade() -> None:
    raise NotImplementedError("No downgrade — restore from a DB backup instead.")
