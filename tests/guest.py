"""Проверка двух независимых браузеров на стенде с включённым Wi-Fi."""
from datetime import datetime, timedelta
import httpx
import os
import ssl
import time
from pathlib import Path

tls = ssl.create_default_context(cafile="private/tls/site.crt")
local = "https://127.0.0.1:" + os.getenv("HTTPS_PORT", "8443")
wifi = Path("private/auth/wifi.txt").read_text().strip()
password = dict(line.split() for line in Path("private/demo.txt").read_text().splitlines())["owner"]
owner = ("owner", password)


def client(url):
    return httpx.Client(base_url=url, verify=tls, timeout=10, trust_env=False)


def check(browser, method, path, status, **kwargs):
    for attempt in range(8):
        response = browser.request(method, path, **kwargs)
        if response.status_code != 429:
            break
        time.sleep(int(response.headers["Retry-After"]) + 2)
    print(method, status, response.status_code, flush=True)
    assert response.status_code == status
    return response


with client(wifi) as a, client(wifi) as b, client(local) as laptop, client(local) as other:
    assert not check(a, "GET", "/api/me", 200).json()["local"]
    check(b, "GET", "/api/me", 403, auth=("sample", "invalid"))
    response = check(a, "POST", "/api/files", 201, files={"file": ("sample.txt", b"guest")})
    link = response.json()["link"]
    path = "/api/files" + link
    try:
        time.sleep(2)
        assert check(b, "GET", link, 200).content == b"guest"
        check(b, "GET", path, 404)
        check(b, "DELETE", path, 404)
        check(b, "PATCH", path, 404, json={"extend": True})
        check(b, "PATCH", path, 404, json={"filename": "other.txt"})
        check(a, "PATCH", path, 400, json={"filename": "other.exe"})
        renamed = check(a, "PATCH", path, 200, json={"filename": "other.txt"})
        assert renamed.json()["filename"] == "other.txt"
        info = check(a, "GET", path, 200).json()
        assert info["filename"] == "other.txt"
        before = info["expires_at"]
        after = check(a, "PATCH", path, 200, json={"extend": True}).json()["expires_at"]
        assert datetime.fromisoformat(after.replace("Z","+00:00")) - datetime.fromisoformat(before.replace("Z","+00:00")) == timedelta(hours=1)
    finally:
        check(a, "DELETE", path, 204)
    check(b, "GET", link, 404)
    check(laptop, "GET", "/api/me", 401, auth=("owner", "invalid"))
    response = check(laptop, "POST", "/api/files", 201, files={"file": ("owner.txt", b"session")}, auth=owner)
    path = "/api/files" + response.json()["link"]
    try:
        check(other, "GET", path, 404, auth=owner)
        check(laptop, "GET", path, 404)
        check(laptop, "GET", path, 200, auth=owner)
    finally:
        check(laptop, "DELETE", path, 204, auth=owner)
print("OK")
