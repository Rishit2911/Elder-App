"""add_paytm_gateway_and_webhooks

Revision ID: 8b9c0d1e2f3a
Revises: 7a8b9c0d1e2f
Create Date: 2026-12-12 22:45:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision: str = '8b9c0d1e2f3a'
down_revision: Union[str, None] = '7a8b9c0d1e2f'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    # 1. Extend subscriptions with multi-provider and mandate tracking fields
    op.add_column('subscriptions', sa.Column('provider_name', sa.String(length=30), nullable=True))
    op.add_column('subscriptions', sa.Column('provider_subscription_id', sa.String(length=120), nullable=True))
    op.add_column('subscriptions', sa.Column('mandate_status', sa.String(length=30), nullable=True))
    op.add_column('subscriptions', sa.Column('payment_mode', sa.String(length=30), server_default='one_time', nullable=False))
    op.add_column('subscriptions', sa.Column('billing_interval', sa.String(length=20), server_default='monthly', nullable=False))
    op.add_column(
        'subscriptions',
        sa.Column('updated_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
    )
    op.create_index('ix_subscriptions_provider_name', 'subscriptions', ['provider_name'], unique=False)
    op.create_index('ix_subscriptions_provider_subscription_id', 'subscriptions', ['provider_subscription_id'], unique=False)

    # 2. Extend payments with provider-independent order tracking, verification, and failure fields
    op.add_column('payments', sa.Column('plan_code', sa.String(length=50), nullable=True))
    op.add_column('payments', sa.Column('billing_interval', sa.String(length=20), nullable=True))
    op.add_column('payments', sa.Column('internal_order_id', sa.String(length=80), nullable=True))
    op.add_column('payments', sa.Column('payment_method', sa.String(length=50), nullable=True))
    op.add_column('payments', sa.Column('payment_flow', sa.String(length=30), server_default='one_time', nullable=False))
    op.add_column('payments', sa.Column('provider_subscription_id', sa.String(length=120), nullable=True))
    op.add_column('payments', sa.Column('provider_response_ref', sa.String(length=255), nullable=True))
    op.add_column('payments', sa.Column('failure_reason', sa.String(length=500), nullable=True))
    op.add_column('payments', sa.Column('verified_at', sa.DateTime(timezone=True), nullable=True))
    op.add_column(
        'payments',
        sa.Column('updated_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
    )
    op.create_index('ix_payments_internal_order_id', 'payments', ['internal_order_id'], unique=True)
    op.create_index('ix_payments_gateway_order_id', 'payments', ['gateway_order_id'], unique=False)
    op.create_index('ix_payments_gateway_payment_id', 'payments', ['gateway_payment_id'], unique=False)
    op.create_index('ix_payments_provider_subscription_id', 'payments', ['provider_subscription_id'], unique=False)
    op.create_index(
        'uq_payments_captured_provider_txn',
        'payments',
        ['gateway_provider', 'gateway_payment_id'],
        unique=True,
        postgresql_where=sa.text("gateway_payment_id IS NOT NULL AND status IN ('captured', 'paid')"),
    )

    # 3. Create payment_webhook_events idempotency & audit log table
    op.create_table(
        'payment_webhook_events',
        sa.Column('id', sa.UUID(), nullable=False),
        sa.Column('provider_name', sa.String(length=30), nullable=False),
        sa.Column('event_key', sa.String(length=160), nullable=False),
        sa.Column('gateway_order_id', sa.String(length=100), nullable=True),
        sa.Column('gateway_payment_id', sa.String(length=100), nullable=True),
        sa.Column('provider_subscription_id', sa.String(length=120), nullable=True),
        sa.Column('event_type', sa.String(length=60), nullable=False),
        sa.Column('processing_status', sa.String(length=30), nullable=False),
        sa.Column('summary_message', sa.String(length=500), nullable=True),
        sa.Column('received_at', sa.DateTime(timezone=True), server_default=sa.text('now()'), nullable=False),
        sa.Column('processed_at', sa.DateTime(timezone=True), nullable=True),
        sa.PrimaryKeyConstraint('id'),
        sa.UniqueConstraint('provider_name', 'event_key', name='uq_webhook_provider_event_key'),
    )
    op.create_index('ix_payment_webhook_events_id', 'payment_webhook_events', ['id'], unique=False)
    op.create_index('ix_payment_webhook_events_provider_name', 'payment_webhook_events', ['provider_name'], unique=False)
    op.create_index('ix_payment_webhook_events_gateway_order_id', 'payment_webhook_events', ['gateway_order_id'], unique=False)
    op.create_index('ix_payment_webhook_events_provider_subscription_id', 'payment_webhook_events', ['provider_subscription_id'], unique=False)


def downgrade() -> None:
    op.drop_index('ix_payment_webhook_events_provider_subscription_id', table_name='payment_webhook_events')
    op.drop_index('ix_payment_webhook_events_gateway_order_id', table_name='payment_webhook_events')
    op.drop_index('ix_payment_webhook_events_provider_name', table_name='payment_webhook_events')
    op.drop_index('ix_payment_webhook_events_id', table_name='payment_webhook_events')
    op.drop_table('payment_webhook_events')

    op.drop_index('uq_payments_captured_provider_txn', table_name='payments')
    op.drop_index('ix_payments_provider_subscription_id', table_name='payments')
    op.drop_index('ix_payments_gateway_payment_id', table_name='payments')
    op.drop_index('ix_payments_gateway_order_id', table_name='payments')
    op.drop_index('ix_payments_internal_order_id', table_name='payments')
    op.drop_column('payments', 'updated_at')
    op.drop_column('payments', 'verified_at')
    op.drop_column('payments', 'failure_reason')
    op.drop_column('payments', 'provider_response_ref')
    op.drop_column('payments', 'provider_subscription_id')
    op.drop_column('payments', 'payment_flow')
    op.drop_column('payments', 'payment_method')
    op.drop_column('payments', 'internal_order_id')
    op.drop_column('payments', 'billing_interval')
    op.drop_column('payments', 'plan_code')

    op.drop_index('ix_subscriptions_provider_subscription_id', table_name='subscriptions')
    op.drop_index('ix_subscriptions_provider_name', table_name='subscriptions')
    op.drop_column('subscriptions', 'updated_at')
    op.drop_column('subscriptions', 'billing_interval')
    op.drop_column('subscriptions', 'payment_mode')
    op.drop_column('subscriptions', 'mandate_status')
    op.drop_column('subscriptions', 'provider_subscription_id')
    op.drop_column('subscriptions', 'provider_name')
