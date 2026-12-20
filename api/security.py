"""Проверяю адрес клиента и права до обращения к данным."""
import os
import secrets
from ipaddress import ip_address, ip_network
from pathlib import Path

from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPBasic

from accounts import RIGHTS, FILE, read_users, digest

basic = HTTPBasic(auto_error=False)
PROXY = os.getenv("TRUSTED_PROXY", "10.1.1.5")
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
                raise HTTPException(403, "Доступ с этого адреса закрыт")
    except (ValueError, OSError):
        raise HTTPException(503, "Не могу проверить список доступа")

    if path in ("/api/health", "/api/hello") or not path.startswith("/api/"):
        return
    user = read_users().get(credentials.username) if credentials else None
    if not user or not secrets.compare_digest(user["hash"], digest(credentials.password, user["salt"])):
        raise HTTPException(401, headers={"WWW-Authenticate": 'Basic realm="DocDrop"'})
    if request.method not in RIGHTS[user["role"]]:
        raise HTTPException(403, "Недостаточно прав")
    request.state.account = user["id"]
    request.state.role = user["role"]
