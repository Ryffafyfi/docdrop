"""Проверяю адрес клиента и права до обращения к данным."""
import os
import logging
from time import perf_counter
from fastapi import Response
from prometheus_client import Counter, Histogram, generate_latest, CONTENT_TYPE_LATEST
import secrets
from ipaddress import ip_address, ip_network
from pathlib import Path

from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPBasic

from accounts import RIGHTS, FILE, read_users, digest

requests = Counter("docdrop_requests", "Requests", ["method", "status"])
duration = Histogram("docdrop_duration_seconds", "HTTP duration")
denied = Counter("docdrop_denied", "Denied requests", ["reason"])
basic = HTTPBasic(auto_error=False)
log = logging.getLogger("uvicorn.error")
PROXY = os.getenv("TRUSTED_PROXY", "10.1.1.5")
GUEST = {"GET", "POST", "PATCH", "DELETE"}
DENY = FILE.with_name("deny.txt")


def authorize(request: Request, credentials=Depends(basic)):
    path = request.url.path
    if path == "/api/health" and "x-real-ip" not in request.headers:
        return
    if os.getenv("BALANCE_DEMO") == "1":
        if path == "/api/hello":
            return
        raise HTTPException(403)
    # Доверяю заголовку nginx только на соединении от HAProxy.
    if request.client.host != PROXY:
        raise HTTPException(403)
    try:
        address = ip_address(request.headers.get("x-real-ip", ""))
        for line in DENY.read_text(encoding="utf-8-sig").splitlines():
            cidr = line.partition("#")[0].strip()
            if cidr and address in ip_network(cidr):
                denied.labels("acl").inc()
                log.warning("ACL_DENIED")
                raise HTTPException(403, "Доступ с этого адреса закрыт")
    except (ValueError, OSError):
        raise HTTPException(503, "Не могу проверить список доступа")

    if path in ("/api/health", "/api/hello") or not path.startswith("/api/"):
        return
    if path == "/api/admin" or path.startswith("/api/admin/"):
        from admin import authenticate
        try:
            return authenticate(request, credentials, request.app.state.db)
        except HTTPException as error:
            denied.labels("login" if error.status_code == 401 else "role").inc()
            raise
    if "authorization" not in request.headers:
        if path not in ("/api/me", "/api/files") and not path.startswith("/api/files/"):
            raise HTTPException(401)
        if request.method not in GUEST:
            raise HTTPException(403, "Действие недоступно гостю")
        request.state.account = request.state.role = "guest"
        return
    user = read_users().get(credentials.username) if credentials else None
    if not user or not secrets.compare_digest(user["hash"], digest(credentials.password, user["salt"])):
        denied.labels("login").inc()
        log.warning("AUTH_FAILED")
        raise HTTPException(401, "Проверьте логин и пароль")
    if request.method not in RIGHTS[user["role"]]:
        denied.labels("role").inc()
        log.warning("ROLE_DENIED")
        raise HTTPException(403, "Недостаточно прав")
    request.state.account = user["id"]
    request.state.role = user["role"]


def install(app):
    @app.middleware("http")
    async def measure(request, call_next):
        if request.url.path == "/metrics":
            if request.client.host not in ("10.1.1.6", "10.1.2.12"):
                return Response(status_code=403)
            return Response(generate_latest(), headers={"Content-Type": CONTENT_TYPE_LATEST})
        if request.url.path == "/api/health":
            return await call_next(request)
        start = perf_counter()
        status = 500
        try:
            response = await call_next(request)
            status = response.status_code
            return response
        finally:
            requests.labels(request.method, str(status)).inc()
            duration.observe(perf_counter() - start)
            if status >= 500:
                log.error("API_FAILURE status=%s", status)
