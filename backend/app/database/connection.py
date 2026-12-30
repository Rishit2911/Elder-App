from typing import Any, AsyncGenerator, Dict, Tuple
from urllib.parse import parse_qsl, urlencode, urlsplit, urlunsplit
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from app.core.config import settings


def normalize_async_database_url(raw_url: str) -> Tuple[str, Dict[str, Any]]:
    """
    Normalize Postgres connection strings (postgresql://, postgres://, psycopg)
    for SQLAlchemy + asyncpg and map sslmode query params into connect_args.
    """
    url = (raw_url or "").strip()
    if not url:
        return url, {}

    if url.startswith("postgres://"):
        url = "postgresql+asyncpg://" + url[len("postgres://"):]
    elif url.startswith("postgresql://"):
        url = "postgresql+asyncpg://" + url[len("postgresql://"):]
    elif url.startswith("postgresql+psycopg2://"):
        url = "postgresql+asyncpg://" + url[len("postgresql+psycopg2://"):]
    elif url.startswith("postgresql+psycopg://"):
        url = "postgresql+asyncpg://" + url[len("postgresql+psycopg://"):]

    parts = urlsplit(url)
    query_pairs = parse_qsl(parts.query, keep_blank_values=True)
    sslmode = None
    filtered_pairs = []
    for k, v in query_pairs:
        if k.lower() == "sslmode":
            sslmode = v.lower()
        else:
            filtered_pairs.append((k, v))

    connect_args: Dict[str, Any] = {}
    hostname = (parts.hostname or "").lower()
    if sslmode in {"require", "verify-ca", "verify-full"}:
        connect_args["ssl"] = "require"
    elif sslmode is None and (
        hostname.endswith(".supabase.com")
        or hostname.endswith(".supabase.co")
        or hostname.endswith(".render.com")
    ):
        connect_args["ssl"] = "require"

    normalized_url = urlunsplit((
        parts.scheme,
        parts.netloc,
        parts.path,
        urlencode(filtered_pairs),
        parts.fragment,
    ))
    return normalized_url, connect_args


def normalize_sync_database_url(raw_url: str) -> str:
    """Return a standard postgresql:// URI suitable for psql / libpq tools."""
    url = (raw_url or "").strip()
    for prefix in (
        "postgresql+asyncpg://",
        "postgresql+psycopg2://",
        "postgresql+psycopg://",
        "postgres://",
    ):
        if url.startswith(prefix):
            return "postgresql://" + url[len(prefix):]
    return url


_ASYNC_DATABASE_URL, _ASYNC_CONNECT_ARGS = normalize_async_database_url(settings.DATABASE_URL)

# Create async engine for PostgreSQL
engine = create_async_engine(
    _ASYNC_DATABASE_URL,
    echo=settings.DEBUG,
    pool_size=10,
    max_overflow=20,
    pool_pre_ping=True,
    connect_args=_ASYNC_CONNECT_ARGS,
)

# Async session factory
AsyncSessionLocal = async_sessionmaker(
    bind=engine,
    class_=AsyncSession,
    expire_on_commit=False,
    autoflush=False
)


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    """
    FastAPI dependency yielding an asynchronous SQLAlchemy database session.
    Automatically handles commit/rollback on request completion.
    """
    async with AsyncSessionLocal() as session:
        try:
            yield session
            await session.commit()
        except Exception:
            await session.rollback()
            raise
        finally:
            await session.close()

