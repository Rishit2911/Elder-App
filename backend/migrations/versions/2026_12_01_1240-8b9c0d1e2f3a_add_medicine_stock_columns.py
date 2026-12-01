"""add remaining_quantity and total_quantity to medicines

Revision ID: 8b9c0d1e2f3a
Revises: 7a8b9c0d1e2f
Create Date: 2026-12-01 12:40:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision: str = "8b9c0d1e2f3a"
down_revision: Union[str, Sequence[str], None] = "7a8b9c0d1e2f"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column(
        "medicines",
        sa.Column("remaining_quantity", sa.Integer(), server_default="30", nullable=False),
    )
    op.add_column(
        "medicines",
        sa.Column("total_quantity", sa.Integer(), server_default="30", nullable=False),
    )


def downgrade() -> None:
    op.drop_column("medicines", "total_quantity")
    op.drop_column("medicines", "remaining_quantity")
