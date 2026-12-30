"""
Idempotent PostgreSQL schema bootstrap & reconciliation script.

Fixes fresh databases initialized from init_db.sql AND repairs existing databases
where init_db.sql was stamped straight to Alembic head without running intermediate
migrations (3c4d5e6f7a8b -> 8b9c0d1e2f3a). Preserves all existing user data.
"""

import asyncio
import logging
from typing import Dict, List, Tuple

from sqlalchemy import inspect, text
from sqlalchemy.ext.asyncio import create_async_engine
from sqlalchemy.pool import NullPool

from app.core.config import settings
from app.database.base import Base
from app.database.connection import normalize_async_database_url
import app.models  # noqa: F401 - register all SQLAlchemy tables on Base.metadata

logger = logging.getLogger("schema_sync")

TARGET_ALEMBIC_REVISION = "8b9c0d1e2f3a"

# Columns added by migrations 3c4d5e6f7a8b .. 8b9c0d1e2f3a that init_db.sql lacks
MISSING_COLUMN_STATEMENTS: Dict[str, List[Tuple[str, str]]] = {
    "family_photos": [
        ("file_path", "ALTER TABLE family_photos ADD COLUMN IF NOT EXISTS file_path VARCHAR(500)"),
        ("file_mime_type", "ALTER TABLE family_photos ADD COLUMN IF NOT EXISTS file_mime_type VARCHAR(50)"),
        ("file_size_bytes", "ALTER TABLE family_photos ADD COLUMN IF NOT EXISTS file_size_bytes INTEGER"),
        ("original_filename", "ALTER TABLE family_photos ADD COLUMN IF NOT EXISTS original_filename VARCHAR(255)"),
    ],
    "medicines": [
        ("total_quantity", "ALTER TABLE medicines ADD COLUMN IF NOT EXISTS total_quantity INTEGER NOT NULL DEFAULT 30"),
        ("remaining_quantity", "ALTER TABLE medicines ADD COLUMN IF NOT EXISTS remaining_quantity INTEGER NOT NULL DEFAULT 30"),
    ],
    "caregiver_profiles": [
        ("languages", "ALTER TABLE caregiver_profiles ADD COLUMN IF NOT EXISTS languages VARCHAR(200)"),
        ("specializations", "ALTER TABLE caregiver_profiles ADD COLUMN IF NOT EXISTS specializations VARCHAR(300)"),
        ("service_area", "ALTER TABLE caregiver_profiles ADD COLUMN IF NOT EXISTS service_area VARCHAR(150)"),
    ],
    "doctor_profiles": [
        ("clinic_address", "ALTER TABLE doctor_profiles ADD COLUMN IF NOT EXISTS clinic_address VARCHAR(250)"),
        ("clinic_city", "ALTER TABLE doctor_profiles ADD COLUMN IF NOT EXISTS clinic_city VARCHAR(100)"),
        ("clinic_locality", "ALTER TABLE doctor_profiles ADD COLUMN IF NOT EXISTS clinic_locality VARCHAR(100)"),
        ("contact_phone", "ALTER TABLE doctor_profiles ADD COLUMN IF NOT EXISTS contact_phone VARCHAR(30)"),
        ("available_days", "ALTER TABLE doctor_profiles ADD COLUMN IF NOT EXISTS available_days VARCHAR(100)"),
        ("available_hours", "ALTER TABLE doctor_profiles ADD COLUMN IF NOT EXISTS available_hours VARCHAR(100)"),
        ("is_active", "ALTER TABLE doctor_profiles ADD COLUMN IF NOT EXISTS is_active BOOLEAN NOT NULL DEFAULT TRUE"),
    ],
    "bookings": [
        ("service_address", "ALTER TABLE bookings ADD COLUMN IF NOT EXISTS service_address TEXT"),
    ],
    "subscriptions": [
        ("provider_name", "ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS provider_name VARCHAR(30)"),
        ("provider_subscription_id", "ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS provider_subscription_id VARCHAR(120)"),
        ("mandate_status", "ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS mandate_status VARCHAR(30)"),
        ("payment_mode", "ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS payment_mode VARCHAR(30) NOT NULL DEFAULT 'one_time'"),
        ("billing_interval", "ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS billing_interval VARCHAR(20) NOT NULL DEFAULT 'monthly'"),
        ("updated_at", "ALTER TABLE subscriptions ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now()"),
    ],
    "payments": [
        ("plan_code", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS plan_code VARCHAR(50)"),
        ("billing_interval", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS billing_interval VARCHAR(20)"),
        ("internal_order_id", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS internal_order_id VARCHAR(80)"),
        ("payment_method", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS payment_method VARCHAR(50)"),
        ("payment_flow", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS payment_flow VARCHAR(30) NOT NULL DEFAULT 'one_time'"),
        ("provider_subscription_id", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS provider_subscription_id VARCHAR(120)"),
        ("provider_response_ref", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS provider_response_ref VARCHAR(255)"),
        ("failure_reason", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS failure_reason VARCHAR(500)"),
        ("verified_at", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS verified_at TIMESTAMPTZ"),
        ("updated_at", "ALTER TABLE payments ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now()"),
    ],
}

POST_COLUMN_DDL: List[str] = [
    "CREATE INDEX IF NOT EXISTS ix_doctor_profiles_clinic_city ON doctor_profiles (clinic_city)",
    "CREATE INDEX IF NOT EXISTS ix_doctor_profiles_clinic_locality ON doctor_profiles (clinic_locality)",
    "CREATE INDEX IF NOT EXISTS ix_doctor_profiles_is_active ON doctor_profiles (is_active)",
    "CREATE INDEX IF NOT EXISTS ix_subscriptions_provider_name ON subscriptions (provider_name)",
    "CREATE INDEX IF NOT EXISTS ix_subscriptions_provider_subscription_id ON subscriptions (provider_subscription_id)",
    "CREATE UNIQUE INDEX IF NOT EXISTS ix_payments_internal_order_id ON payments (internal_order_id)",
    "CREATE INDEX IF NOT EXISTS ix_payments_gateway_order_id ON payments (gateway_order_id)",
    "CREATE INDEX IF NOT EXISTS ix_payments_gateway_payment_id ON payments (gateway_payment_id)",
    "CREATE INDEX IF NOT EXISTS ix_payments_provider_subscription_id ON payments (provider_subscription_id)",
    (
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_captured_provider_txn "
        "ON payments (gateway_provider, gateway_payment_id) "
        "WHERE gateway_payment_id IS NOT NULL AND status IN ('captured', 'paid')"
    ),
    "ALTER TABLE caregiver_profiles DROP CONSTRAINT IF EXISTS caregiver_profiles_verification_status_check",
    (
        "ALTER TABLE caregiver_profiles ADD CONSTRAINT caregiver_profiles_verification_status_check "
        "CHECK (verification_status IN ('pending', 'under_review', 'approved', 'verified', 'rejected', 'resubmission_required', 'suspended'))"
    ),
    """
    INSERT INTO services (title, category, description, base_hourly_rate, icon_key)
    SELECT 'Elderly Day Companion', 'daily_companion',
           'Friendly companion for walking, conversations, reading, and gentle assistance.',
           250.00, 'volunteer_activism_rounded'
    WHERE NOT EXISTS (SELECT 1 FROM services WHERE category = 'daily_companion')
    """,
    """
    INSERT INTO services (title, category, description, base_hourly_rate, icon_key)
    SELECT 'Nursing & Medication Care', 'nursing_care',
           'Certified nursing support for injections, vitals tracking, dressing, and catheter care.',
           450.00, 'medical_services_rounded'
    WHERE NOT EXISTS (SELECT 1 FROM services WHERE category = 'nursing_care')
    """,
    """
    INSERT INTO services (title, category, description, base_hourly_rate, icon_key)
    SELECT 'Senior Mobility & Physiotherapy', 'physiotherapy',
           'Assistance with gentle stretching, joint mobility exercises, and fall prevention.',
           400.00, 'accessibility_new_rounded'
    WHERE NOT EXISTS (SELECT 1 FROM services WHERE category = 'physiotherapy')
    """,
]


def _sync_missing_schema_sync(sync_conn) -> Dict[str, int]:
    """Create missing ORM tables/columns/indexes idempotently without losing existing data."""
    sync_conn.execute(text('CREATE EXTENSION IF NOT EXISTS "uuid-ossp"'))
    sync_conn.execute(text('CREATE EXTENSION IF NOT EXISTS "pgcrypto"'))

    inspector = inspect(sync_conn)
    existing_tables_before = set(inspector.get_table_names(schema="public"))

    # Create any missing ORM tables (no-op for existing tables)
    Base.metadata.create_all(bind=sync_conn, checkfirst=True)

    inspector = inspect(sync_conn)
    existing_tables_after = set(inspector.get_table_names(schema="public"))
    created_tables = len(existing_tables_after - existing_tables_before)

    added_columns = 0
    for table_name, col_ddls in MISSING_COLUMN_STATEMENTS.items():
        if table_name not in existing_tables_after:
            continue
        existing_cols = {c["name"] for c in inspector.get_columns(table_name, schema="public")}
        for col_name, ddl in col_ddls:
            if col_name not in existing_cols:
                sync_conn.execute(text(ddl))
                added_columns += 1

    for stmt in POST_COLUMN_DDL:
        sync_conn.execute(text(stmt))

    # Ensure alembic_version matches head
    sync_conn.execute(
        text("CREATE TABLE IF NOT EXISTS alembic_version (version_num VARCHAR(32) NOT NULL PRIMARY KEY)")
    )
    current_rev = sync_conn.execute(text("SELECT version_num FROM alembic_version LIMIT 1")).scalar()
    if current_rev is None:
        sync_conn.execute(
            text("INSERT INTO alembic_version (version_num) VALUES (:rev)"),
            {"rev": TARGET_ALEMBIC_REVISION},
        )
    elif current_rev != TARGET_ALEMBIC_REVISION:
        sync_conn.execute(
            text("UPDATE alembic_version SET version_num = :rev"),
            {"rev": TARGET_ALEMBIC_REVISION},
        )

    return {"created_tables": created_tables, "added_columns": added_columns}


async def ensure_database_schema() -> Dict[str, int]:
    """Ensure all 50 ORM tables, columns, indexes, and constraints exist on PostgreSQL."""
    async_url, connect_args = normalize_async_database_url(settings.DATABASE_URL)
    sync_engine = create_async_engine(
        async_url,
        poolclass=NullPool,
        connect_args=connect_args,
    )
    try:
        async with sync_engine.begin() as conn:
            return await conn.run_sync(_sync_missing_schema_sync)
    finally:
        await sync_engine.dispose()


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    summary = asyncio.run(ensure_database_schema())
    print(f"Schema sync complete: created_tables={summary['created_tables']}, added_columns={summary['added_columns']}")
