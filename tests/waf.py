"""Проверяю локальный HTTPS-вход DocDrop. Запускаю после минуты без обращений."""
from pathlib import Path
import os
import ssl
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen

port = int(os.getenv("HTTPS_PORT", "8443"))
base = f"https://127.0.0.1:{port}"
tls = ssl.create_default_context(cafile=str(Path("private/tls/site.crt")))


def check(method, path, expected):
    try:
        with urlopen(Request(base + path, method=method), context=tls, timeout=8) as response:
            status = response.status
            retry = None
    except HTTPError as error:
        status = error.code
        retry = error.headers.get("Retry-After")
        error.close()
    print(method, path, status, flush=True)
    if status != expected:
        raise SystemExit(f"Expected HTTP {expected}, got {status}. Check the request window.")
    return retry


if __name__ == "__main__":
    check("GET", "/", 200)
    check("GET", "/app.js", 200)
    check("PUT", "/api/hello", 405)
    check("GET", "/private/check", 403)
    for _ in range(6):
        check("GET", "/api/hello", 200)
    retry = check("GET", "/api/hello", 429)
    if not retry or not retry.isdigit() or not 1 <= int(retry) <= 60:
        raise SystemExit("Expected Retry-After in seconds")
    print(f"Retry-After: {retry}", flush=True)
    time.sleep(int(retry) + 1)
    check("GET", "/api/hello", 200)
