r"""Local HTTPS mobile launcher for Elder Seva.

Serves Elder-App/build/web and proxies /api/* over HTTPS on port 8080 so iOS Safari
and Android browsers unlock hardware GPS (Geolocator) and WebRTC live camera
without extra Windows Firewall ports.

Usage:
    .\venv\Scripts\python.exe run_https_mobile.py
    .\venv\Scripts\python.exe run_https_mobile.py --port 8000
"""
import argparse
import ipaddress
import mimetypes
import os
import socket
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import List, Tuple

import httpx
import uvicorn
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import ExtendedKeyUsageOID, NameOID
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import FileResponse, Response
from starlette.routing import Route

from app.main import app as fastapi_backend_app

BACKEND_UPSTREAM = "http://127.0.0.1:8000"
WEB_BUILD_DIR = (Path(__file__).resolve().parent.parent / "Elder-App" / "build" / "web").resolve()
CERT_DIR = Path(tempfile.gettempdir()) / "elder_seva_https_dev"
_SERVE_IN_PROCESS_ONLY = False

_HOP_HEADERS = {
    "connection",
    "keep-alive",
    "proxy-authenticate",
    "proxy-authorization",
    "te",
    "trailers",
    "transfer-encoding",
    "upgrade",
    "host",
    "content-length",
}
_NO_CACHE_FILES = {
    "index.html",
    "flutter_bootstrap.js",
    "flutter_service_worker.js",
    "main.dart.js",
    "version.json",
}


def detect_lan_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            ip = s.getsockname()[0]
            if ip and not ip.startswith("127."):
                return ip
    except Exception:
        pass
    try:
        return socket.gethostbyname(socket.gethostname())
    except Exception:
        return "127.0.0.1"


def detect_all_lan_ips(primary_ip: str) -> List[str]:
    ips = [primary_ip]
    try:
        _, _, addr_list = socket.gethostbyname_ex(socket.gethostname())
        for addr in addr_list:
            if (
                addr
                and not addr.startswith("127.")
                and not addr.startswith("169.254.")
                and addr not in ips
            ):
                ips.append(addr)
    except Exception:
        pass
    return ips


def ensure_dev_tls_certs(lan_ip: str) -> Tuple[Path, Path, Path]:
    CERT_DIR.mkdir(parents=True, exist_ok=True)
    ca_key_path = CERT_DIR / "ca_key.pem"
    ca_pem_path = CERT_DIR / "ca_cert.pem"
    ca_der_path = CERT_DIR / "elder-seva-ca.cer"
    srv_key_path = CERT_DIR / "server_key.pem"
    srv_cert_path = CERT_DIR / "server_cert.pem"
    ip_marker_path = CERT_DIR / "lan_ip_v2.txt"

    now = datetime.now(timezone.utc)
    ca_needs_gen = not (ca_key_path.exists() and ca_pem_path.exists() and ca_der_path.exists())
    if ca_needs_gen:
        ca_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        ca_name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Elder Seva Local Dev CA")])
        ca_cert = (
            x509.CertificateBuilder()
            .subject_name(ca_name)
            .issuer_name(ca_name)
            .public_key(ca_key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(days=1))
            .not_valid_after(now + timedelta(days=820))
            .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
            .add_extension(x509.SubjectKeyIdentifier.from_public_key(ca_key.public_key()), critical=False)
            .add_extension(
                x509.KeyUsage(
                    digital_signature=True,
                    key_encipherment=False,
                    content_commitment=False,
                    data_encipherment=False,
                    key_agreement=False,
                    key_cert_sign=True,
                    crl_sign=True,
                    encipher_only=False,
                    decipher_only=False,
                ),
                critical=True,
            )
            .sign(ca_key, hashes.SHA256())
        )
        ca_key_path.write_bytes(
            ca_key.private_bytes(
                encoding=serialization.Encoding.PEM,
                format=serialization.PrivateFormat.TraditionalOpenSSL,
                encryption_algorithm=serialization.NoEncryption(),
            )
        )
        ca_pem_path.write_bytes(ca_cert.public_bytes(serialization.Encoding.PEM))
        ca_der_path.write_bytes(ca_cert.public_bytes(serialization.Encoding.DER))
    else:
        ca_key = serialization.load_pem_private_key(ca_key_path.read_bytes(), password=None)
        ca_cert = x509.load_pem_x509_certificate(ca_pem_path.read_bytes())

    all_ips = detect_all_lan_ips(lan_ip)
    ips_marker = ",".join(sorted(all_ips))
    prev_ip = ip_marker_path.read_text().strip() if ip_marker_path.exists() else ""
    srv_needs_gen = not (srv_key_path.exists() and srv_cert_path.exists()) or prev_ip != ips_marker
    if srv_needs_gen:
        srv_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        srv_name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, lan_ip)])
        san_entries = [
            x509.DNSName("localhost"),
            x509.IPAddress(ipaddress.ip_address("127.0.0.1")),
        ]
        for candidate_ip in all_ips:
            try:
                addr_obj = ipaddress.ip_address(candidate_ip)
                if str(addr_obj) != "127.0.0.1":
                    san_entries.append(x509.IPAddress(addr_obj))
            except ValueError:
                san_entries.append(x509.DNSName(candidate_ip))

        srv_cert = (
            x509.CertificateBuilder()
            .subject_name(srv_name)
            .issuer_name(ca_cert.subject)
            .public_key(srv_key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(days=1))
            .not_valid_after(now + timedelta(days=365))
            .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
            .add_extension(x509.SubjectKeyIdentifier.from_public_key(srv_key.public_key()), critical=False)
            .add_extension(
                x509.AuthorityKeyIdentifier.from_issuer_public_key(ca_key.public_key()),
                critical=False,
            )
            .add_extension(
                x509.KeyUsage(
                    digital_signature=True,
                    key_encipherment=True,
                    content_commitment=False,
                    data_encipherment=False,
                    key_agreement=False,
                    key_cert_sign=False,
                    crl_sign=False,
                    encipher_only=False,
                    decipher_only=False,
                ),
                critical=True,
            )
            .add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.SERVER_AUTH]), critical=False)
            .add_extension(x509.SubjectAlternativeName(san_entries), critical=False)
            .sign(ca_key, hashes.SHA256())
        )
        srv_key_path.write_bytes(
            srv_key.private_bytes(
                encoding=serialization.Encoding.PEM,
                format=serialization.PrivateFormat.TraditionalOpenSSL,
                encryption_algorithm=serialization.NoEncryption(),
            )
        )
        chain_bytes = srv_cert.public_bytes(serialization.Encoding.PEM) + ca_cert.public_bytes(serialization.Encoding.PEM)
        srv_cert_path.write_bytes(chain_bytes)
        ip_marker_path.write_text(ips_marker)

    return ca_der_path, srv_cert_path, srv_key_path


async def _handle_ca_download(request: Request) -> Response:
    lan_ip = detect_lan_ip()
    ca_der_path, _, _ = ensure_dev_tls_certs(lan_ip)
    return Response(
        content=ca_der_path.read_bytes(),
        media_type="application/x-x509-ca-cert",
        headers={"Content-Disposition": 'attachment; filename="elder-seva-ca.cer"'},
    )


async def _call_in_process_backend(request: Request, body: bytes) -> Response:
    path = request.url.path
    query = f"?{request.url.query}" if request.url.query else ""
    headers = {k: v for k, v in request.headers.items() if k.lower() not in _HOP_HEADERS}
    client_host = request.client.host if request.client else "127.0.0.1"
    headers["x-forwarded-for"] = client_host
    headers["x-forwarded-proto"] = "https"

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=fastapi_backend_app),
        base_url="https://local-backend",
        timeout=30.0,
    ) as local_client:
        upstream = await local_client.request(
            method=request.method,
            url=f"{path}{query}",
            headers=headers,
            content=body,
        )
    resp_headers = {k: v for k, v in upstream.headers.items() if k.lower() not in _HOP_HEADERS}
    return Response(content=upstream.content, status_code=upstream.status_code, headers=resp_headers)


async def _proxy_to_backend(request: Request) -> Response:
    path = request.url.path
    query = f"?{request.url.query}" if request.url.query else ""
    body = await request.body()
    if _SERVE_IN_PROCESS_ONLY:
        return await _call_in_process_backend(request, body)

    headers = {k: v for k, v in request.headers.items() if k.lower() not in _HOP_HEADERS}
    client_host = request.client.host if request.client else "127.0.0.1"
    headers["x-forwarded-for"] = client_host
    headers["x-forwarded-proto"] = "https"

    try:
        async with httpx.AsyncClient(timeout=30.0) as client:
            upstream = await client.request(
                method=request.method,
                url=f"{BACKEND_UPSTREAM}{path}{query}",
                headers=headers,
                content=body,
            )
        resp_headers = {k: v for k, v in upstream.headers.items() if k.lower() not in _HOP_HEADERS}
        return Response(content=upstream.content, status_code=upstream.status_code, headers=resp_headers)
    except httpx.ConnectError:
        return await _call_in_process_backend(request, body)


async def _serve_web_or_api(request: Request) -> Response:
    path = request.url.path
    if path == "/ca.cer" or path == "/elder-seva-ca.cer":
        return await _handle_ca_download(request)

    if path.startswith("/api/") or path in ("/docs", "/redoc", "/openapi.json", "/health"):
        return await _proxy_to_backend(request)

    if not WEB_BUILD_DIR.exists():
        return Response(
            content=(
                "Flutter web build not found at Elder-App/build/web.\n"
                "Run `flutter build web` inside Elder-App first."
            ),
            status_code=503,
            media_type="text/plain",
        )

    rel_path = path.lstrip("/") or "index.html"
    candidate = (WEB_BUILD_DIR / rel_path).resolve()
    if not str(candidate).startswith(str(WEB_BUILD_DIR)) or not candidate.is_file():
        candidate = WEB_BUILD_DIR / "index.html"

    mime, _ = mimetypes.guess_type(str(candidate))
    headers = {}
    if candidate.name in _NO_CACHE_FILES:
        headers["Cache-Control"] = "no-cache, no-store, must-revalidate"
    return FileResponse(str(candidate), media_type=mime, headers=headers)


gateway_app = Starlette(
    routes=[
        Route(
            "/{full_path:path}",
            _serve_web_or_api,
            methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "HEAD"],
        )
    ]
)


def main():
    global _SERVE_IN_PROCESS_ONLY
    parser = argparse.ArgumentParser(description="Elder Seva Local HTTPS Mobile Server")
    parser.add_argument(
        "--port",
        type=int,
        default=int(os.getenv("MOBILE_HTTPS_PORT", "8080")),
        help="Port to serve HTTPS web + API on (default: 8080; use 8000 if firewall only allows port 8000).",
    )
    args = parser.parse_args()
    port = args.port
    _SERVE_IN_PROCESS_ONLY = (port == 8000)

    lan_ip = detect_lan_ip()
    _, srv_cert, srv_key = ensure_dev_tls_certs(lan_ip)
    print("\n============================================================", flush=True)
    print("  ELDER SEVA MOBILE HTTPS SERVER READY", flush=True)
    print(f"  Open on iPhone / Mobile:  https://{lan_ip}:{port}", flush=True)
    print(f"  Trust CA Profile (if needed): https://{lan_ip}:{port}/ca.cer", flush=True)
    print("============================================================\n", flush=True)
    uvicorn.run(
        gateway_app,
        host="0.0.0.0",
        port=port,
        ssl_certfile=str(srv_cert),
        ssl_keyfile=str(srv_key),
    )


if __name__ == "__main__":
    main()
