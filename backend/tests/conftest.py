import asyncio
import pytest
from fastapi.testclient import TestClient
from app.main import app
from app.database.connection import engine


@pytest.fixture(scope="session")
def client():
    """TestClient for FastAPI routes."""
    with TestClient(app) as test_client:
        yield test_client


@pytest.fixture(scope="session", autouse=True)
def dispose_engine_after_tests():
    yield
    try:
        asyncio.run(engine.dispose())
    except Exception:
        pass


