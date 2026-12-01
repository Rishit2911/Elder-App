"""create ai_chat_history table

Revision ID: 7a8b9c0d1e2f
Revises: 6f7a8b9c0d1e
Create Date: 2026-12-01 12:15:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


# revision identifiers, used by Alembic.
revision: str = "7a8b9c0d1e2f"
down_revision: Union[str, Sequence[str], None] = "6f7a8b9c0d1e"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "ai_chat_history",
        sa.Column("id", postgresql.UUID(as_uuid=True), nullable=False),
        sa.Column("user_id", postgresql.UUID(as_uuid=True), nullable=False),
        sa.Column("senior_id", postgresql.UUID(as_uuid=True), nullable=True),
        sa.Column("session_id", sa.String(length=64), nullable=False),
        sa.Column("role", sa.String(length=20), nullable=False),
        sa.Column("assistant_name", sa.String(length=20), server_default="RAM", nullable=False),
        sa.Column("message_text", sa.Text(), nullable=False),
        sa.Column("intent_detected", sa.String(length=100), nullable=True),
        sa.Column("is_private", sa.Boolean(), server_default=sa.text("true"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["senior_id"], ["senior_profiles.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["user_id"], ["users.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("ix_ai_chat_history_user_id", "ai_chat_history", ["user_id"], unique=False)
    op.create_index("ix_ai_chat_history_session_id", "ai_chat_history", ["session_id"], unique=False)


def downgrade() -> None:
    op.drop_index("ix_ai_chat_history_session_id", table_name="ai_chat_history")
    op.drop_index("ix_ai_chat_history_user_id", table_name="ai_chat_history")
    op.drop_table("ai_chat_history")
