"""DocDrop API — загрузка документов, короткие ссылки, аккаунты и сессии.

Сервис работает с тремя хранилищами:
  Postgres — источник истины: таблица files (метаданные и сам файл);
  Redis    — сессии (session:{id}) и кеш метаданных (file:{token}, 60 секунд);
  RabbitMQ — события для worker: file_uploaded, file_downloaded, file_updated, file_deleted.

Ссылка на скачивание — https://<сайт>/<token>, где token — случайная последовательность букв и цифр.
"""
import json
import os
import secrets
import socket
import string
from urllib.parse import quote

import pika
import psycopg
import redis
from fastapi import FastAPI, HTTPException, Request, Response, UploadFile
from fastapi.responses import JSONResponse
from psycopg.rows import dict_row
from pydantic import BaseModel

INSTANCE = socket.gethostname()  # api-1 или api-2: в ответах видно, какая копия ответила
QUEUE = "files"
MAX_SIZE = 5 * 1024 * 1024       # 5 МБ
SESSION_TTL = 24 * 3600          # сессия живёт сутки и продлевается при каждом запросе
CACHE_TTL = 60                   # метаданные в кеше живут 60 секунд
FILE_TTL = "1 hour"              # сколько хранится файл (интервал Postgres)
TOKEN_ALPHABET = string.ascii_letters + string.digits
TOKEN_LENGTH = 24

DATABASE_URL = os.environ["DATABASE_URL"]
cache = redis.Redis.from_url(
    os.environ["REDIS_URL"], socket_timeout=2, socket_connect_timeout=2, decode_responses=True
)
credentials = pika.PlainCredentials(os.environ["RABBITMQ_USER"], os.environ["RABBITMQ_PASSWORD"])
RABBIT_NODES = [
    pika.ConnectionParameters(host=host, credentials=credentials, socket_timeout=2, blocked_connection_timeout=5)
    for host in os.environ["RABBITMQ_HOSTS"].split(",")
]

from fastapi import Depends
from fastapi import Form
from fastapi.responses import HTMLResponse
from accounts import digest, FILE
from security import GUEST, authorize, RIGHTS, install

app = FastAPI(title="DocDrop API", dependencies=[Depends(authorize)],
              docs_url=None, redoc_url=None, openapi_url=None)
install(app)


@app.get("/api/me")
def me(request: Request):
    role = request.state.role
    wifi = FILE.with_name("wifi.txt")
    return {"role": role, "methods": sorted(GUEST if role == "guest" else RIGHTS[role]),
            "wifi": wifi.read_text().strip() if wifi.exists() else "",
            "local": request.headers.get("x-lan-port") != "444"}


# ---------- Подключения к хранилищам ----------

def db():
    """Новое подключение на каждый запрос: после failover оно само найдёт новый primary."""
    return psycopg.connect(DATABASE_URL, row_factory=dict_row)


from admin import register
register(app, db)


def connect_to_broker():
    """Подключиться к первому живому узлу кластера RabbitMQ."""
    for node in RABBIT_NODES:
        try:
            return pika.BlockingConnection(node)
        except Exception as error:  # узел недоступен (или его имя уже не резолвится) — пробуем следующий
            last_error = error
    raise last_error


def publish(event_type, token):
    """Положить событие в quorum-очередь files."""
    connection = connect_to_broker()
    try:
        channel = connection.channel()
        channel.confirm_delivery()  # ждём, пока брокер подтвердит, что сообщение сохранено
        channel.queue_declare(QUEUE, durable=True, arguments={"x-queue-type": "quorum"})
        body = json.dumps({"type": event_type, "token": token, "api": INSTANCE})
        channel.basic_publish("", QUEUE, body, pika.BasicProperties(delivery_mode=2))
    finally:
        connection.close()


def notify(event_type, token):
    """Некритичное событие: если брокер недоступен, сама операция всё равно выполнена."""
    try:
        publish(event_type, token)
    except Exception as error:
        print(f"[{INSTANCE}] событие {event_type} не отправлено: {type(error).__name__}", flush=True)


def to_json(row):
    return json.dumps(row, default=lambda value: value.isoformat())  # datetime → строка ISO


def new_token():
    """Короткий случайный токен для ссылки. secrets — криптостойкий генератор, его не угадать."""
    return "".join(secrets.choice(TOKEN_ALPHABET) for _ in range(TOKEN_LENGTH))


def extension(filename):
    return os.path.splitext(filename)[1].lower()


def clean_name(filename):
    """Оставляем только имя файла: «../../etc/passwd» превращается в «passwd»."""
    name = os.path.basename((filename or "file").replace("\\", "/")).strip()
    if not name or len(name) > 200 or not name.isprintable():
        raise HTTPException(400, "Недопустимое имя файла")
    return name


# ---------- Сессии ----------

def current_session(request: Request, response: Response):
    """Привязываю сессию к аккаунту, чтобы смена логина не открывала чужие файлы."""
    account = request.state.account
    cookie = "guest_sid" if account == "guest" else "sid"
    sid = request.cookies.get(cookie)
    if sid and cache.get(f"session:{sid}") == account:
        cache.expire(f"session:{sid}", SESSION_TTL)
        return sid
    sid = secrets.token_urlsafe(32)
    cache.set(f"session:{sid}", account, ex=SESSION_TTL)
    response.set_cookie(cookie, sid, max_age=SESSION_TTL, httponly=True, secure=True, samesite="lax")
    return sid


# ---------- Эндпоинты ----------

@app.get("/api/hello")
def hello():
    return {"message": "Hello from DocDrop API", "instance": INSTANCE}


@app.get("/api/health")
def health():
    return {"status": "ok", "instance": INSTANCE}


@app.post("/api/files", status_code=201)
def upload_file(file: UploadFile, request: Request, response: Response, password: str = Form("")):
    if len(password) > 128:
        raise HTTPException(400, "Пароль длиннее 128 символов")
    salt = secrets.token_hex(16)
    verifier = salt + ":" + digest(password, salt) if password else None
    sid = current_session(request, response)
    content = file.file.read(MAX_SIZE + 1)
    if len(content) > MAX_SIZE:
        raise HTTPException(413, "Файл больше 5 МБ")
    token = new_token()
    with db() as conn:
        if conn.execute("SELECT paused FROM upload_policy FOR SHARE").fetchone()["paused"]:
            raise HTTPException(403, "Приём новых файлов временно приостановлен")
        conn.execute(
            """INSERT INTO files (token, session_id, filename, size, content, status, expires_at, password_hash)
               VALUES (%s, %s, %s, %s, %s, 'pending', now() + %s::interval, %s)""",
            (token, sid, clean_name(file.filename), len(content), content, FILE_TTL, verifier),
        )
    # Событие отправляем после коммита: worker не должен получить токен раньше, чем появится строка.
    try:
        publish("file_uploaded", token)
    except Exception:
        # Компенсация: без события файл навсегда остался бы в pending
        with db() as conn:
            conn.execute("DELETE FROM files WHERE token = %s", (token,))
        raise HTTPException(503, "Брокер сообщений недоступен, попробуйте ещё раз")
    return {"token": token, "link": f"/{token}", "status": "pending", "instance": INSTANCE}


@app.get("/api/files")
def list_files(request: Request, response: Response):
    sid = current_session(request, response)
    with db() as conn:
        files = conn.execute(
            """SELECT id, token, filename, size, blocked, status, downloads, created_at, expires_at, password_hash IS NOT NULL AS protected
               FROM files WHERE session_id = %s ORDER BY created_at DESC""",
            (sid,),
        ).fetchall()
    return {"files": files, "instance": INSTANCE}


@app.get("/api/files/{token}")
def get_file(token: str, request: Request, response: Response):
    """Метаданные файла по схеме cache-aside: Redis → (промах) Postgres → запись в Redis."""
    sid = current_session(request, response)
    key = f"file:{token}"
    cached = cache.get(key)
    if cached:
        meta, source = json.loads(cached), "cache"
    else:
        with db() as conn:
            row = conn.execute(
                """SELECT token, session_id, filename, size, sha256, status, downloads, created_at, expires_at
                   FROM files WHERE token = %s""",
                (token,),
            ).fetchone()
        if row is None:
            raise HTTPException(404, "Файл не найден")
        cache.set(key, to_json(row), ex=CACHE_TTL)
        meta, source = json.loads(to_json(row)), "db"
    # Чужой файл → 404, а не 403: не раскрываем, что такой токен вообще существует
    if meta.pop("session_id") != sid:
        raise HTTPException(404, "Файл не найден")
    return {**meta, "source": source, "instance": INSTANCE}


class FileChange(BaseModel):
    filename: str | None = None  # новое имя
    extend: bool = False         # продлить срок жизни ещё на FILE_TTL (1 час)


@app.patch("/api/files/{token}")
def change_file(token: str, change: FileChange, request: Request, response: Response):
    """Переименовать и/или продлить свой файл: UPDATE в БД → удалить ключ кеша → событие в брокер."""
    sid = current_session(request, response)
    with db() as conn:
        row = conn.execute(
            """SELECT filename, expires_at, blocked, status, expires_at <= now() AS expired
               FROM files WHERE token = %s AND session_id = %s FOR UPDATE""", (token, sid)
        ).fetchone()
        if row is None:
            raise HTTPException(404, "Файл не найден")
        if row["blocked"] or row["status"] != "clean":
            raise HTTPException(403, "Изменять можно только доступный файл")
        if row["expired"]:
            raise HTTPException(410, "Ссылка уже истекла")
        if not change.extend and not change.filename:
            raise HTTPException(400, "Укажите имя файла или продлите ссылку")
        new_name = row["filename"]
        if change.filename is not None:
            new_name = clean_name(change.filename)
            # Расширение менять нельзя: worker проверял файл со старым расширением
            if extension(new_name) != extension(row["filename"]):
                raise HTTPException(400, "Нельзя менять расширение файла")
            conn.execute("UPDATE files SET filename = %s WHERE token = %s", (new_name, token))
        if change.extend:
            row = conn.execute(
                """UPDATE files SET expires_at = expires_at + %s::interval
                   WHERE token = %s AND session_id = %s RETURNING expires_at""",
                (FILE_TTL, token, sid),
            ).fetchone()
    cache.delete(f"file:{token}")  # инвалидация: следующее чтение возьмёт свежие данные из БД
    notify("file_updated", token)
    return {"token": token, "updated": True, "filename": new_name, "expires_at": row["expires_at"], "instance": INSTANCE}


@app.delete("/api/files/{token}", status_code=204)
def delete_file(token: str, request: Request, response: Response):
    sid = current_session(request, response)
    with db() as conn:
        deleted = conn.execute(
            "DELETE FROM files WHERE token = %s AND session_id = %s", (token, sid)
        ).rowcount
    if not deleted:
        raise HTTPException(404, "Файл не найден")
    cache.delete(f"file:{token}")
    notify("file_deleted", token)


@app.get("/{token}")
def download(token: str):
    return send_file(token, None)


@app.post("/{token}")
def unlock(token: str, password: str = Form("")):
    return send_file(token, password)


def send_file(token, password):
    """Скачивание по ссылке — без сессии: так файл и передают другому человеку."""
    with db() as conn:
        row = conn.execute(
            "SELECT filename, password_hash, blocked, status, expires_at < now() AS expired FROM files WHERE token = %s",
            (token,),
        ).fetchone()
    if row is None:
        raise HTTPException(404, "Файл не найден")
    if row["blocked"]:
        raise HTTPException(403, "Ссылка заблокирована модератором")
    if row["expired"]:
        raise HTTPException(410, "Срок действия ссылки истёк")
    if row["status"] == "pending":
        raise HTTPException(409, "Файл ещё проверяется")
    if row["status"] != "clean":
        raise HTTPException(403, "Файл не прошёл проверку")
    if row["password_hash"]:
        salt, expected = row["password_hash"].split(":")
        if not password or len(password) > 128 or not secrets.compare_digest(expected, digest(password, salt)):
            warning = "" if password is None else "<p>Пароль не подошёл. Попробуйте ещё раз.</p>"
            return HTMLResponse("""<!doctype html><html lang="ru"><meta charset="utf-8">
              <meta name="viewport" content="width=device-width,initial-scale=1">
              <title>DocDrop · Скачать файл</title>
              <style>body{font:18px system-ui;color:#123445;background:#eef5f5;margin:12vh auto;padding:24px;max-width:420px}
              input,button{box-sizing:border-box;width:100%;padding:16px;border:1px solid #aac3c3;border-radius:12px;font:inherit;margin-top:16px}
              button{background:#006b61;color:white}</style><b>DocDrop</b><h1>Файл защищён</h1>
              """ + warning + """<form method="post"><label>Пароль от отправителя
              <input name="password" type="password" required maxlength="128" autocomplete="off"></label>
              <button>Скачать файл</button></form></html>""", status_code=200 if password is None else 403)
    with db() as conn:
        data = conn.execute("SELECT content FROM files WHERE token = %s AND NOT blocked AND status = 'clean' AND expires_at > now()", (token,)).fetchone()
    if not data:
        raise HTTPException(410)
    notify("file_downloaded", token)
    return Response(
        data["content"],
        media_type="application/octet-stream",  # браузер не будет исполнять файл, только сохранит
        headers={"Content-Disposition": f"attachment; filename*=UTF-8''{quote(row['filename'])}"},
    )


# ---------- Ошибки хранилищ, булет понятный ответ 503 вместо «500 Internal Server Error» ----------

def unavailable(what, error):
    print(f"[{INSTANCE}] {what} недоступен: {type(error).__name__}", flush=True)
    return JSONResponse({"detail": f"{what} недоступен", "instance": INSTANCE}, status_code=503)


@app.exception_handler(psycopg.OperationalError)
def database_down(request, error):
    return unavailable("Postgres", error)


@app.exception_handler(redis.RedisError)
def cache_down(request, error):
    return unavailable("Redis", error)


@app.exception_handler(pika.exceptions.AMQPError)
def broker_down(request, error):
    return unavailable("RabbitMQ", error)
