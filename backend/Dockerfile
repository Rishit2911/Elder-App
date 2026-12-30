# ==============================================================================
# Multi-Stage Production Dockerfile for SeniorCare FastAPI Backend
# Python 3.11 Slim Debian
# ==============================================================================

# Stage 1: Build stage
FROM python:3.11-slim as builder

WORKDIR /build

# Install build dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    libpq-dev \
    curl \
    && rm -rf /var/lib/apt/lists/*

# Install python dependencies to virtual environment
COPY requirements.txt .
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
RUN pip install --upgrade pip setuptools wheel && \
    pip install --no-cache-dir -r requirements.txt

# Stage 2: Runtime stage
FROM python:3.11-slim as runner

WORKDIR /app

# Install runtime shared libraries for PostgreSQL & OpenCV
RUN apt-get update && apt-get install -y --no-install-recommends \
    postgresql-client \
    libpq5 \
    libglib2.0-0 \
    libsm6 \
    libxext6 \
    libxrender-dev \
    libgl1 \
    curl \
    && rm -rf /var/lib/apt/lists/*

# Copy virtual environment from builder
COPY --from=builder /opt/venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
ENV PYTHONUNBUFFERED=1
ENV PYTHONDONTWRITEBYTECODE=1

# Create non-root system user for security
RUN groupadd -g 1001 seniorcare && \
    useradd -u 1001 -g seniorcare -s /bin/bash -m seniorcare

# Copy backend application code
COPY --chown=seniorcare:seniorcare . /app

USER seniorcare

EXPOSE 8000

# Health check probe
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD curl -f http://localhost:8000/health || exit 1

CMD ["sh", "-c", "CLEAN_URL=$(python -c \"import os; from app.database.connection import normalize_sync_database_url; print(normalize_sync_database_url(os.environ.get('DATABASE_URL', '')))\") && (psql \"$CLEAN_URL\" -c 'SELECT 1 FROM users LIMIT 1;' >/dev/null 2>&1 || psql \"$CLEAN_URL\" -f init_db.sql) && python -m app.database.schema_sync && uvicorn app.main:app --host 0.0.0.0 --port 8000 --workers 1"]

