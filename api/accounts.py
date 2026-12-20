"""Локальный реестр для двух реплик API. Меняется администратором стенда."""
import argparse
import getpass
import hashlib
import json
import os
import re
import secrets
from pathlib import Path

FILE = Path(os.getenv("USERS_FILE", "private/auth/users.json"))
RIGHTS = {"reader": {"GET"}, "editor": {"GET", "POST", "PATCH"},
          "owner": {"GET", "POST", "PATCH", "DELETE"}}


def read_users():
    return json.loads(FILE.read_text()) if FILE.exists() else {}


def digest(password, salt):
    return hashlib.scrypt(password.encode(), salt=bytes.fromhex(salt),
                          n=16384, r=8, p=1).hex()


def main():
    parser = argparse.ArgumentParser(description="Создать пользователя, изменить роль или отозвать доступ")
    parser.add_argument("name")
    parser.add_argument("role", choices=[*RIGHTS, "remove"])
    args = parser.parse_args()
    if not re.fullmatch("[a-zA-Z0-9_-]{1,40}", args.name):
        parser.error("Допустимы 1–40 латинских букв, цифр, _ и -")
    users = read_users()
    if args.role == "remove":
        users.pop(args.name, None)
    elif args.name in users:
        users[args.name]["role"] = args.role
    else:
        password = getpass.getpass("Пароль (12+ символов ASCII): ")
        if len(password) < 12 or not password.isascii():
            parser.error("Требуется не менее 12 символов ASCII")
        salt = secrets.token_hex(16)
        users[args.name] = dict(role=args.role, salt=salt, hash=digest(password, salt),
                                id=secrets.token_hex(20))
    FILE.parent.mkdir(parents=True, exist_ok=True)
    temp = FILE.with_suffix(".tmp")
    temp.write_text(json.dumps(users, indent=2))
    temp.replace(FILE)


if __name__ == "__main__":
    main()
