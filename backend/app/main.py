import os
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response

from app.api.v1.router import api_router
from app.core.config import settings

app = FastAPI(
    title=settings.PROJECT_NAME,
    version="1.0.0",
    description="Backend REST API for SeniorCare – AI-Powered Elderly Healthcare & Caregiving Platform",
    docs_url="/docs",
    redoc_url="/redoc",
    openapi_url="/openapi.json",
)

# Ensure private storage root exists; files are served strictly via authenticated, ReBAC-protected API endpoints
uploads_dir = os.path.join(os.path.dirname(os.path.dirname(__file__)), "uploads")
os.makedirs(uploads_dir, exist_ok=True)

# Cross-Origin Resource Sharing (CORS) Middleware
# Uses allow_origin_regex to support dynamic Flutter Web dev ports while allowing credentials
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"^https?://.*",
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Mount Version 1 REST API Router
app.include_router(api_router, prefix=settings.API_V1_PREFIX)


@app.get("/health", tags=["Health & Diagnostics"])
@app.get(f"{settings.API_V1_PREFIX}/health", tags=["Health & Diagnostics"])
async def health_check():
    """
    Standard liveness and readiness probe for Docker / Kubernetes orchestrators.
    """
    return {
        "status": "healthy",
        "service": settings.PROJECT_NAME,
        "environment": settings.ENVIRONMENT,
        "version": "1.0.0"
    }


@app.get("/", tags=["Health & Diagnostics"])
async def root():
    """
    Root informational endpoint.
    """
    return {
        "message": "Welcome to SeniorCare API",
        "documentation": "/docs",
        "api_v1": settings.API_V1_PREFIX
    }


@app.get("/ca.cer", tags=["Health & Diagnostics"], include_in_schema=False)
async def download_dev_ca_cert():
    """Serve the local development CA certificate in DER format for iOS Safari profile trust."""
    from run_https_mobile import detect_lan_ip, ensure_dev_tls_certs

    ca_der_path, _, _ = ensure_dev_tls_certs(detect_lan_ip())
    return Response(
        content=ca_der_path.read_bytes(),
        media_type="application/x-x509-ca-cert",
        headers={"Content-Disposition": 'attachment; filename="elder-seva-ca.cer"'},
    )

