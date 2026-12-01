"""phase3_health_family_tables

Revision ID: 3c4d5e6f7a8b
Revises: 1a2b3c4d5e6f
Create Date: 2026-11-17 15:00:00.000000+00:00

"""
from typing import Sequence, Union
from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

# revision identifiers, used by Alembic.
revision: str = '3c4d5e6f7a8b'
down_revision: Union[str, None] = '1a2b3c4d5e6f'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    # 1. health_document_records
    op.create_table(
        'health_document_records',
        sa.Column('id', postgresql.UUID(as_uuid=True), primary_key=True, server_default=sa.text('gen_random_uuid()')),
        sa.Column('senior_id', postgresql.UUID(as_uuid=True), sa.ForeignKey('senior_profiles.id', ondelete='CASCADE'), nullable=False),
        sa.Column('recorded_by_user_id', postgresql.UUID(as_uuid=True), sa.ForeignKey('users.id', ondelete='RESTRICT'), nullable=False),
        sa.Column('title', sa.String(length=200), nullable=False),
        sa.Column('record_type', sa.String(length=50), nullable=False),
        sa.Column('document_date', sa.Date(), nullable=False),
        sa.Column('doctor_or_hospital', sa.String(length=200), nullable=True),
        sa.Column('diagnosis', sa.String(length=250), nullable=True),
        sa.Column('key_points', sa.Text(), nullable=False),
        sa.Column('file_path', sa.String(length=500), nullable=False),
        sa.Column('file_mime_type', sa.String(length=100), nullable=False),
        sa.Column('file_size_bytes', sa.Integer(), server_default='0', nullable=False),
        sa.Column('is_family_shared', sa.Boolean(), server_default='true', nullable=False),
        sa.Column('created_at', sa.DateTime(timezone=True), server_default=sa.text('CURRENT_TIMESTAMP'), nullable=False),
    )
    op.create_index(op.f('ix_health_document_records_id'), 'health_document_records', ['id'], unique=False)
    op.create_index(op.f('ix_health_document_records_senior_id'), 'health_document_records', ['senior_id'], unique=False)

    # 2. senior_allergies_conditions
    op.create_table(
        'senior_allergies_conditions',
        sa.Column('id', postgresql.UUID(as_uuid=True), primary_key=True, server_default=sa.text('gen_random_uuid()')),
        sa.Column('senior_id', postgresql.UUID(as_uuid=True), sa.ForeignKey('senior_profiles.id', ondelete='CASCADE'), nullable=False),
        sa.Column('item_type', sa.String(length=20), nullable=False),
        sa.Column('name', sa.String(length=150), nullable=False),
        sa.Column('severity', sa.String(length=50), nullable=True),
        sa.Column('notes', sa.Text(), nullable=True),
        sa.Column('created_at', sa.DateTime(timezone=True), server_default=sa.text('CURRENT_TIMESTAMP'), nullable=False),
    )
    op.create_index(op.f('ix_senior_allergies_conditions_id'), 'senior_allergies_conditions', ['id'], unique=False)
    op.create_index(op.f('ix_senior_allergies_conditions_senior_id'), 'senior_allergies_conditions', ['senior_id'], unique=False)

    # 3. family_photos
    op.create_table(
        'family_photos',
        sa.Column('id', postgresql.UUID(as_uuid=True), primary_key=True, server_default=sa.text('gen_random_uuid()')),
        sa.Column('senior_id', postgresql.UUID(as_uuid=True), sa.ForeignKey('senior_profiles.id', ondelete='CASCADE'), nullable=False),
        sa.Column('uploaded_by_user_id', postgresql.UUID(as_uuid=True), sa.ForeignKey('users.id', ondelete='SET NULL'), nullable=True),
        sa.Column('title', sa.String(length=200), nullable=False),
        sa.Column('caption', sa.Text(), nullable=True),
        sa.Column('image_url', sa.String(length=500), nullable=False),
        sa.Column('taken_at', sa.Date(), server_default=sa.text('CURRENT_DATE'), nullable=False),
        sa.Column('created_at', sa.DateTime(timezone=True), server_default=sa.text('CURRENT_TIMESTAMP'), nullable=False),
    )
    op.create_index(op.f('ix_family_photos_id'), 'family_photos', ['id'], unique=False)
    op.create_index(op.f('ix_family_photos_senior_id'), 'family_photos', ['senior_id'], unique=False)

    # 4. family_notes
    op.create_table(
        'family_notes',
        sa.Column('id', postgresql.UUID(as_uuid=True), primary_key=True, server_default=sa.text('gen_random_uuid()')),
        sa.Column('senior_id', postgresql.UUID(as_uuid=True), sa.ForeignKey('senior_profiles.id', ondelete='CASCADE'), nullable=False),
        sa.Column('author_user_id', postgresql.UUID(as_uuid=True), sa.ForeignKey('users.id', ondelete='SET NULL'), nullable=True),
        sa.Column('author_name', sa.String(length=150), nullable=False),
        sa.Column('author_role', sa.String(length=50), server_default='Family Member', nullable=False),
        sa.Column('content', sa.Text(), nullable=False),
        sa.Column('color_code', sa.String(length=30), server_default='#FEF3C7', nullable=False),
        sa.Column('is_pinned', sa.Boolean(), server_default='false', nullable=False),
        sa.Column('created_at', sa.DateTime(timezone=True), server_default=sa.text('CURRENT_TIMESTAMP'), nullable=False),
    )
    op.create_index(op.f('ix_family_notes_id'), 'family_notes', ['id'], unique=False)
    op.create_index(op.f('ix_family_notes_senior_id'), 'family_notes', ['senior_id'], unique=False)


def downgrade() -> None:
    op.drop_index(op.f('ix_family_notes_senior_id'), table_name='family_notes')
    op.drop_index(op.f('ix_family_notes_id'), table_name='family_notes')
    op.drop_table('family_notes')

    op.drop_index(op.f('ix_family_photos_senior_id'), table_name='family_photos')
    op.drop_index(op.f('ix_family_photos_id'), table_name='family_photos')
    op.drop_table('family_photos')

    op.drop_index(op.f('ix_senior_allergies_conditions_senior_id'), table_name='senior_allergies_conditions')
    op.drop_index(op.f('ix_senior_allergies_conditions_id'), table_name='senior_allergies_conditions')
    op.drop_table('senior_allergies_conditions')

    op.drop_index(op.f('ix_health_document_records_senior_id'), table_name='health_document_records')
    op.drop_index(op.f('ix_health_document_records_id'), table_name='health_document_records')
    op.drop_table('health_document_records')
