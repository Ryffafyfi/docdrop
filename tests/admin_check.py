"""Проверка ролей на работающем учебном стенде с Wi-Fi."""
import httpx
import os
import secrets
import ssl
import time
from pathlib import Path

tls = ssl.create_default_context(cafile="private/tls/site.crt")
demo = dict(line.split() for line in Path("private/demo.txt").read_text().splitlines())
local = "https://127.0.0.1:" + os.getenv("HTTPS_PORT", "8443")
wifi = Path("private/auth/wifi.txt").read_text().strip()
operator = ("staff_" + secrets.token_hex(4), secrets.token_hex(12))


def check(client, method, path, status, role=None, **options):
    auth = (role, demo[role]) if isinstance(role, str) else role
    for _ in range(6):
        result = client.request(method, path, auth=auth, **options)
        if result.status_code != 429:
            break
        time.sleep(int(result.headers["Retry-After"]) + 2)
    print(method, status, result.status_code, flush=True)
    assert result.status_code == status
    return result


with httpx.Client(base_url=local, verify=tls, trust_env=False, headers={"X-DocDrop-Admin":"1"}) as a, \
     httpx.Client(base_url=wifi, verify=tls, trust_env=False) as g:
    base = "/api/admin"
    users = base + "/users"
    path = users + "/" + operator[0]
    check(g, "GET", "/admin", 403)
    check(g, "GET", base, 403, headers={"X-DocDrop-Admin":"1"})
    check(a, "GET", base, 401)
    check(a, "POST", users, 201, "owner", json=dict(name=operator[0],password=operator[1],role="reader"))
    try:
        assert check(a,"GET",base,200,operator).json()["users"] == []
        check(a,"PATCH",path,403,operator,json={"role":"owner"})
        check(a,"PATCH",path,200,"owner",json={"role":"editor"})
        check(a,"PATCH",base+"/policy",403,operator,json={"paused":False})
        link = check(g,"POST","/api/files",201,files={"file":("test.txt",b"docdrop")}).json()["link"]
        try:
            time.sleep(2)
            files = check(g,"GET","/api/files",200).json()["files"]
            number = next(x["id"] for x in files if "/"+x["token"] == link)
            target = base+"/files/"+str(number)
            check(a,"PATCH",target,403,"reader",json={"blocked":True})
            check(a,"PATCH",target,200,operator,json={"blocked":True})
            check(g,"GET",link,403)
            check(g,"PATCH","/api/files"+link,403,json={"extend":True})
            check(g,"PATCH","/api/files"+link,403,json={"filename":"other.txt"})
            check(a,"PATCH",target,200,operator,json={"blocked":False})
            assert check(g,"GET",link,200).content == b"docdrop"
        finally:
            check(g,"DELETE","/api/files"+link,204)
    finally:
        check(a,"DELETE",path,200,"owner")
    check(a,"GET",base,401,operator)
    print("OK")