"""phase4_marketplace_doctor_tables

Revision ID: 5e6f7a8b9c0d
Revises: 4d5e6f7a8b9c
Create Date: 2026-11-30 20:00:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = '5e6f7a8b9c0d'
down_revision: Union[str, None] = '4d5e6f7a8b9c'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    # 1. Add extra marketplace columns to caregiver_profiles
    op.add_column('caregiver_profiles', sa.Column('languages', sa.String(length=200), nullable=True))
    op.add_column('caregiver_profiles', sa.Column('specializations', sa.String(length=300), nullable=True))
    op.add_column('caregiver_profiles', sa.Column('service_area', sa.String(length=150), nullable=True))

    # 2. Add extra doctor directory columns to doctor_profiles
    op.add_column('doctor_profiles', sa.Column('clinic_address', sa.String(length=250), nullable=True))
    op.add_column('doctor_profiles', sa.Column('clinic_city', sa.String(length=100), nullable=True))
    op.add_column('doctor_profiles', sa.Column('clinic_locality', sa.String(length=100), nullable=True))
    op.add_column('doctor_profiles', sa.Column('contact_phone', sa.String(length=30), nullable=True))
    op.add_column('doctor_profiles', sa.Column('available_days', sa.String(length=100), nullable=True))
    op.add_column('doctor_profiles', sa.Column('available_hours', sa.String(length=100), nullable=True))
    op.add_column('doctor_profiles', sa.Column('is_active', sa.Boolean(), server_default='true', nullable=False))
    op.create_index(op.f('ix_doctor_profiles_clinic_city'), 'doctor_profiles', ['clinic_city'], unique=False)
    op.create_index(op.f('ix_doctor_profiles_clinic_locality'), 'doctor_profiles', ['clinic_locality'], unique=False)
    op.create_index(op.f('ix_doctor_profiles_is_active'), 'doctor_profiles', ['is_active'], unique=False)

    # 3. Add service_address to bookings
    op.add_column('bookings', sa.Column('service_address', sa.Text(), nullable=True))

    # 4. Create caregiver_unavailable_dates
    op.create_table(
        'caregiver_unavailable_dates',
        sa.Column('id', sa.UUID(), nullable=False),
        sa.Column('caregiver_id', sa.UUID(), nullable=False),
        sa.Column('unavailable_date', sa.Date(), nullable=False),
        sa.Column('reason', sa.String(length=200), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(['caregiver_id'], ['caregiver_profiles.id'], ondelete='CASCADE'),
        sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_caregiver_unavailable_dates_id'), 'caregiver_unavailable_dates', ['id'], unique=False)
    op.create_index(op.f('ix_caregiver_unavailable_dates_caregiver_id'), 'caregiver_unavailable_dates', ['caregiver_id'], unique=False)

    # 5. Create marketplace_disputes
    op.create_table(
        'marketplace_disputes',
        sa.Column('id', sa.UUID(), nullable=False),
        sa.Column('booking_id', sa.UUID(), nullable=False),
        sa.Column('complainant_user_id', sa.UUID(), nullable=False),
        sa.Column('category', sa.String(length=60), nullable=False),
        sa.Column('description', sa.Text(), nullable=False),
        sa.Column('status', sa.String(length=30), server_default='open', nullable=False),
        sa.Column('resolution_notes', sa.Text(), nullable=True),
        sa.Column('resolved_by_admin_id', sa.UUID(), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), nullable=False),
        sa.Column('resolved_at', sa.DateTime(timezone=True), nullable=True),
        sa.ForeignKeyConstraint(['booking_id'], ['bookings.id'], ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['complainant_user_id'], ['users.id'], ondelete='RESTRICT'),
        sa.ForeignKeyConstraint(['resolved_by_admin_id'], ['users.id'], ondelete='SET NULL'),
        sa.PrimaryKeyConstraint('id')
    )
    op.create_index(op.f('ix_marketplace_disputes_id'), 'marketplace_disputes', ['id'], unique=False)
    op.create_index(op.f('ix_marketplace_disputes_booking_id'), 'marketplace_disputes', ['booking_id'], unique=False)
    op.create_index(op.f('ix_marketplace_disputes_status'), 'marketplace_disputes', ['status'], unique=False)


def downgrade() -> None:
    op.drop_table('marketplace_disputes')
    op.drop_table('caregiver_unavailable_dates')
    op.drop_column('bookings', 'service_address')
    op.drop_index(op.f('ix_doctor_profiles_is_active'), table_name='doctor_profiles')
    op.drop_index(op.f('ix_doctor_profiles_clinic_locality'), table_name='doctor_profiles')
    op.drop_index(op.f('ix_doctor_profiles_clinic_city'), table_name='doctor_profiles')
    op.drop_column('doctor_profiles', 'is_active')
    op.drop_column('doctor_profiles', 'available_hours')
    op.drop_column('doctor_profiles', 'available_days')
    op.drop_column('doctor_profiles', 'contact_phone')
    op.drop_column('doctor_profiles', 'clinic_locality')
    op.drop_column('doctor_profiles', 'clinic_city')
    op.drop_column('doctor_profiles', 'clinic_address')
    op.drop_column('caregiver_profiles', 'service_area')
    op.drop_column('caregiver_profiles', 'specializations')
    op.drop_column('caregiver_profiles', 'languages')
