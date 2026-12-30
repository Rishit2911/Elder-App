import pytest

from app.database.connection import (
    normalize_async_database_url,
    normalize_sync_database_url,
)
from app.database.schema_sync import ensure_database_schema


def test_normalize_async_database_url_schemes_and_ssl():
    url, args = normalize_async_database_url(
        "postgresql://user:pass@aws-0-ap-south-1.pooler.supabase.com:5432/postgres?sslmode=require"
    )
    assert url == "postgresql+asyncpg://user:pass@aws-0-ap-south-1.pooler.supabase.com:5432/postgres"
    assert args == {"ssl": "require"}

    url2, args2 = normalize_async_database_url(
        "postgres://elder:secret@dpg-123.oregon-postgres.render.com/elder_seva_db"
    )
    assert url2 == "postgresql+asyncpg://elder:secret@dpg-123.oregon-postgres.render.com/elder_seva_db"
    assert args2 == {"ssl": "require"}

    url3, args3 = normalize_async_database_url(
        "postgresql+asyncpg://seniorcare_admin:pw@localhost:5432/seniorcare_db"
    )
    assert url3 == "postgresql+asyncpg://seniorcare_admin:pw@localhost:5432/seniorcare_db"
    assert args3 == {}


def test_normalize_sync_database_url():
    assert (
        normalize_sync_database_url("postgresql+asyncpg://u:p@host:5432/db")
        == "postgresql://u:p@host:5432/db"
    )
    assert (
        normalize_sync_database_url("postgres://u:p@host:5432/db")
        == "postgresql://u:p@host:5432/db"
    )


@pytest.mark.asyncio
async def test_ensure_database_schema_idempotent():
    summary = await ensure_database_schema()
    assert summary["created_tables"] == 0
    assert summary["added_columns"] == 0
