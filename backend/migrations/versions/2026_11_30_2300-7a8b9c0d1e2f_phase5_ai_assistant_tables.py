"""phase5_ai_assistant_tables

Revision ID: 7a8b9c0d1e2f
Revises: 6f7a8b9c0d1e
Create Date: 2026-11-30 23:00:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = '7a8b9c0d1e2f'
down_revision: Union[str, None] = '6f7a8b9c0d1e'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    # 1. Create ai_conversations table
    op.create_table(
        'ai_conversations',
        sa.Column('id', sa.UUID(), nullable=False),
        sa.Column('senior_id', sa.UUID(), nullable=False),
        sa.Column('user_id', sa.UUID(), nullable=False),
        sa.Column('title', sa.String(length=200), nullable=True),
        sa.Column('is_active', sa.Boolean(), server_default='true', nullable=False),
        sa.Column('created_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
        sa.Column('updated_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
        sa.ForeignKeyConstraint(['senior_id'], ['senior_profiles.id'], ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['user_id'], ['users.id'], ondelete='CASCADE'),
        sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_ai_conversations_id'), 'ai_conversations', ['id'], unique=False)
    op.create_index(op.f('ix_ai_conversations_senior_id'), 'ai_conversations', ['senior_id'], unique=False)
    op.create_index(op.f('ix_ai_conversations_user_id'), 'ai_conversations', ['user_id'], unique=False)

    # 2. Create ai_messages table
    op.create_table(
        'ai_messages',
        sa.Column('id', sa.UUID(), nullable=False),
        sa.Column('conversation_id', sa.UUID(), nullable=False),
        sa.Column('role', sa.String(length=20), nullable=False),
        sa.Column('content', sa.Text(), nullable=False),
        sa.Column('detected_language', sa.String(length=10), nullable=True),
        sa.Column('detected_intent', sa.String(length=50), nullable=True),
        sa.Column('tool_calls_json', postgresql.JSONB(astext_type=sa.Text()), nullable=True),
        sa.Column('audio_url', sa.String(length=500), nullable=True),
        sa.Column('latency_ms', sa.Integer(), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
        sa.ForeignKeyConstraint(['conversation_id'], ['ai_conversations.id'], ondelete='CASCADE'),
        sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_ai_messages_id'), 'ai_messages', ['id'], unique=False)
    op.create_index(op.f('ix_ai_messages_conversation_id'), 'ai_messages', ['conversation_id'], unique=False)

    # 3. Create ai_action_logs table
    op.create_table(
        'ai_action_logs',
        sa.Column('id', sa.UUID(), nullable=False),
        sa.Column('conversation_id', sa.UUID(), nullable=False),
        sa.Column('message_id', sa.UUID(), nullable=True),
        sa.Column('senior_id', sa.UUID(), nullable=False),
        sa.Column('initiating_user_id', sa.UUID(), nullable=False),
        sa.Column('action_name', sa.String(length=60), nullable=False),
        sa.Column('action_parameters', postgresql.JSONB(astext_type=sa.Text()), server_default=sa.text("'{}'::jsonb"), nullable=False),
        sa.Column('confirmation_required', sa.Boolean(), server_default='true', nullable=False),
        sa.Column('confirmation_status', sa.String(length=30), server_default='pending', nullable=False),
        sa.Column('confirmation_token', sa.String(length=64), nullable=True),
        sa.Column('expires_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('executed_at', sa.DateTime(timezone=True), nullable=True),
        sa.Column('result_summary', sa.Text(), nullable=True),
        sa.Column('error_message', sa.Text(), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
        sa.Column('updated_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
        sa.CheckConstraint(
            "confirmation_status IN ('pending', 'confirmed', 'cancelled', 'executed', 'failed', 'expired')",
            name='ai_action_logs_confirmation_status_check'
        ),
        sa.ForeignKeyConstraint(['conversation_id'], ['ai_conversations.id'], ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['message_id'], ['ai_messages.id'], ondelete='SET NULL'),
        sa.ForeignKeyConstraint(['senior_id'], ['senior_profiles.id'], ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['initiating_user_id'], ['users.id'], ondelete='CASCADE'),
        sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_ai_action_logs_id'), 'ai_action_logs', ['id'], unique=False)
    op.create_index(op.f('ix_ai_action_logs_conversation_id'), 'ai_action_logs', ['conversation_id'], unique=False)
    op.create_index(op.f('ix_ai_action_logs_senior_id'), 'ai_action_logs', ['senior_id'], unique=False)
    op.create_index(op.f('ix_ai_action_logs_confirmation_token'), 'ai_action_logs', ['confirmation_token'], unique=False)


def downgrade() -> None:
    op.drop_table('ai_action_logs')
    op.drop_table('ai_messages')
    op.drop_table('ai_conversations')
