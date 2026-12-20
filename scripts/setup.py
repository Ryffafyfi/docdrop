"""Первый запуск учебного стенда из корня проекта."""
from pathlib import Path
import json
import os
import secrets
import subprocess
import sys

os.umask(0o077)
Path("private/logs").mkdir(parents=True, exist_ok=True)
sys.path.insert(0, "api")
from accounts import digest, RIGHTS, FILE

if not Path("private/tls/site.pem").exists():
    subprocess.run([sys.executable, "scripts/cert.py"], check=True)

env = Path(".env")
if not env.exists():
    template = Path(".env.example").read_text(encoding="utf8").splitlines()
    for i, line in enumerate(template):
        key = line.partition("=")[0]
        if key in {"POSTGRES_PASSWORD", "REDIS_PASSWORD", "REPLICATION_PASSWORD",
                   "RABBITMQ_PASSWORD", "RABBITMQ_ERLANG_COOKIE"}:
            template[i] = key + "=" + secrets.token_hex(18)
    env.write_bytes(("\n".join(template) + "\n").encode())
# Исправляю окончания строк в уже созданных файлах без смены паролей.
for path in (env, Path("private/demo.txt")):
    if path.exists():
        data = path.read_bytes()
        if b"\r\n" in data:
            path.write_bytes(data.replace(b"\r\n", b"\n"))

FILE.parent.mkdir(parents=True, exist_ok=True)
deny = FILE.with_name("deny.txt")
if not deny.exists():
    deny.write_text("# CIDR, one per line\n192.0.2.0/24\n")
if not FILE.exists():
    users = {}
    with Path("private/demo.txt").open("x", encoding="utf8", newline="\n") as file:
        for role in RIGHTS:
            password, salt = secrets.token_urlsafe(18), secrets.token_hex(16)
            users[role] = dict(role=role, salt=salt, hash=digest(password, salt),
                               id=secrets.token_hex(20))
            print(role, password, file=file)
    FILE.write_text(json.dumps(users, indent=2))
    print("Local demo accounts: private/demo.txt")

if not any(line.startswith("GRAFANA_PASSWORD=") for line in env.read_text(encoding="utf8").splitlines()):
    with env.open("a", encoding="utf8", newline="\n") as out:
        print("\nGRAFANA_PASSWORD=" + secrets.token_hex(18), file=out)
