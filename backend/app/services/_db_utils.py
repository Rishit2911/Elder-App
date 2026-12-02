import asyncio
from sqlalchemy.ext.asyncio import AsyncSession

async def add_maybe_await(db: AsyncSession, obj):
    """Add an object to the session, awaiting if the call returns a coroutine (e.g., when using AsyncMock in tests)."""
    result = db.add(obj)
    if asyncio.iscoroutine(result):
        await result
    # No need to return anything
