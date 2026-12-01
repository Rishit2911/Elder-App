"""update_caregiver_verification_status_check

Revision ID: 6f7a8b9c0d1e
Revises: 5e6f7a8b9c0d
Create Date: 2026-11-30 20:15:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision: str = '6f7a8b9c0d1e'
down_revision: Union[str, None] = '5e6f7a8b9c0d'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.execute("ALTER TABLE caregiver_profiles DROP CONSTRAINT IF EXISTS caregiver_profiles_verification_status_check")
    op.execute(
        "ALTER TABLE caregiver_profiles ADD CONSTRAINT caregiver_profiles_verification_status_check "
        "CHECK (verification_status IN ('pending', 'under_review', 'approved', 'verified', 'rejected', 'resubmission_required', 'suspended'))"
    )


def downgrade() -> None:
    op.execute("ALTER TABLE caregiver_profiles DROP CONSTRAINT IF EXISTS caregiver_profiles_verification_status_check")
    op.execute(
        "ALTER TABLE caregiver_profiles ADD CONSTRAINT caregiver_profiles_verification_status_check "
        "CHECK (verification_status IN ('pending', 'verified', 'rejected', 'suspended'))"
    )
