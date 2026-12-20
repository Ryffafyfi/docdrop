from pathlib import Path
import ssl
import time
import os

import httpx

def main():
    demo = dict(line.split() for line in Path("private/demo.txt").read_text().splitlines())
    port = os.getenv("HTTPS_PORT", "8443")
    tls = ssl.create_default_context(cafile="private/tls/site.crt")
    with httpx.Client(base_url=f"https://127.0.0.1:{port}", verify=tls, timeout=10, trust_env=False) as client:
        def check(method, path, role, expected, **options):
            auth = (role, demo[role]) if role else None
            response = client.request(method, path, auth=auth, **options)
            if response.status_code == 429:
                delay = int(response.headers["Retry-After"])
                assert 1 <= delay <= 60
                print("Retry-After", delay)
                time.sleep(delay + 4)
                response = client.request(method, path, auth=auth, **options)
            print(method, role, response.status_code)
            assert response.status_code == expected
            return response

        sample = {"file": ("sample.txt", b"local")}
        check("GET", "/api/files", None, 401)
        check("POST", "/api/files", "reader", 403, files=sample)
        check("DELETE", "/api/files/AAAAAAAA", "editor", 403)
        token = check("POST", "/api/files", "owner", 201, files=sample).json()["token"]
        path = "/api/files/" + token
        sid = client.cookies.get("sid")
        try:
            for _ in range(15):
                meta = check("GET", path, "owner", 200).json()
                if meta["status"] == "clean":
                    break
                time.sleep(1)
            assert meta["status"] == "clean"
            assert check("GET", path, "owner", 200).json()["source"] == "cache"
            check("PATCH", path, "owner", 200, json={"filename": "renamed.txt"})
            assert check("GET", path, "owner", 200).json()["filename"] == "renamed.txt"
            assert check("GET", "/" + token, None, 200).content == b"local"
            check("GET", path, "reader", 404)
        finally:
            client.cookies.clear()
            client.cookies.set("sid", sid, domain="127.0.0.1", path="/")
            check("DELETE", path, "owner", 204)
        check("GET", path, "owner", 404)


if __name__ == "__main__":
    main()
