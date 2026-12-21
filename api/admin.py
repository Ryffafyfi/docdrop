"""Панель модерации. Не выдаём токены, имена документов, cookie и содержимое."""
import logging
import secrets
from fastapi import HTTPException, Request
from pydantic import BaseModel, Field, SecretStr
from typing import Literal
from accounts import digest, read_users

log = logging.getLogger("uvicorn.error")


class Role(BaseModel):
    role: Literal["reader", "editor", "owner"]


class NewUser(Role):
    name: str = Field(pattern=r"^[a-zA-Z0-9_-]{1,40}$")
    password: SecretStr


class Moderation(BaseModel):
    blocked: bool


class Policy(BaseModel):
    paused: bool


def authenticate(request, credentials, db):
    if request.headers.get("x-lan-port") != "443" or request.headers.get("x-docdrop-admin") != "1":
        raise HTTPException(403, "Только локальная панель")
    if not credentials:
        raise HTTPException(401, "Требуется вход")
    name = credentials.username
    user = read_users().get(name)
    if not user:
        with db() as conn:
            user = conn.execute("SELECT role, salt, hash FROM staff WHERE name=%s", (name,)).fetchone()
    if not user or not secrets.compare_digest(user["hash"], digest(credentials.password, user["salt"])):
        log.warning("AUTH_FAILED")
        raise HTTPException(401, "Неверные данные входа")
    request.state.name = name
    request.state.role = user["role"]
    if request.method == "GET" and request.url.path == "/api/admin":
        return
    if request.url.path.startswith("/api/admin/files/") and user["role"] in ("editor", "owner"):
        return
    if user["role"] != "owner":
        log.warning("ROLE_DENIED")
        raise HTTPException(403, "Недостаточно прав")


def register(app, db):
    app.state.db = db

    @app.get("/api/admin")
    def overview(request: Request, before: int | None = None):
        with db() as conn:
            files = conn.execute("""
                SELECT id, size, status, downloads, expires_at, blocked
                FROM files WHERE expires_at > now() AND id < %s ORDER BY id DESC LIMIT 21
            """, (before if before is not None else 2**63-1,)).fetchall()
            paused = conn.execute("SELECT paused FROM upload_policy").fetchone()["paused"]
            users = []
            if request.state.role == "owner":
                users = [dict(name=n, role=u["role"], fixed=True) for n,u in read_users().items()]
                users += conn.execute("SELECT name, role FROM staff ORDER BY name").fetchall()
        return dict(role=request.state.role, name=request.state.name, files=files[:20],
                    more=len(files)>20, paused=paused, users=users)

    @app.patch("/api/admin/files/{number}")
    def moderate(number: int, change: Moderation, request: Request):
        with db() as conn:
            updated = conn.execute("UPDATE files SET blocked=%s WHERE id=%s AND expires_at>now()",
                                   (change.blocked, number))
            if not updated.rowcount:
                raise HTTPException(404, "Ссылка удалена или истекла")
        log.info("MODERATION actor=%s file=%s blocked=%s", request.state.name, number, change.blocked)
        return change

    @app.patch("/api/admin/policy")
    def policy(change: Policy, request: Request):
        with db() as conn:
            conn.execute("UPDATE upload_policy SET paused=%s", (change.paused,))
        log.info("UPLOAD_POLICY actor=%s paused=%s", request.state.name, change.paused)
        return change

    @app.post("/api/admin/users", status_code=201)
    def create(user: NewUser, request: Request):
        password = user.password.get_secret_value()
        if not (12 <= len(password) <= 128 and password.isascii() and password.isprintable()):
            raise HTTPException(400, "Пароль должен содержать 12–128 печатных символов ASCII")
        if user.name in read_users():
            raise HTTPException(409, "Имя занято")
        salt = secrets.token_hex(16)
        with db() as conn:
            result = conn.execute("INSERT INTO staff VALUES (%s,%s,%s,%s) ON CONFLICT DO NOTHING",
                                  (user.name, user.role, salt, digest(password, salt)))
            if not result.rowcount:
                raise HTTPException(409, "Имя занято")
        log.info("STAFF_CREATED actor=%s user=%s role=%s", request.state.name, user.name, user.role)
        return {"name": user.name}

    @app.patch("/api/admin/users/{name}")
    @app.delete("/api/admin/users/{name}")
    def manage(name: str, request: Request, change: Role | None = None):
        if name == request.state.name or name in read_users():
            raise HTTPException(403, "Нельзя менять свой или системный аккаунт")
        with db() as conn:
            if request.method == "DELETE":
                result = conn.execute("DELETE FROM staff WHERE name=%s", (name,))
            elif change:
                result = conn.execute("UPDATE staff SET role=%s WHERE name=%s", (change.role, name))
            else:
                raise HTTPException(400, "Выберите роль")
            if not result.rowcount:
                raise HTTPException(404, "Пользователь не найден")
        log.info("STAFF_CHANGED actor=%s user=%s method=%s", request.state.name, name, request.method)
        return {"ok": True}
