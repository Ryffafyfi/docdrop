"""Запуск из корня: python tests/security_test.py. Сеть и хранилища не нужны."""
from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, "api")
from fastapi import Depends, FastAPI, Response
from fastapi.testclient import TestClient
from accounts import digest
import security

app = FastAPI(dependencies=[Depends(security.authorize)])



@app.get("/api/hello")
def hello():
    return {"ok": True}


@app.delete("/api/files/sample")
def delete():
    return Response(status_code=204)


def client_at(host):
    async def with_address(scope, receive, send):
        scope["client"] = (host, 3210)
        await app(scope, receive, send)
    return TestClient(with_address)


class AccessTest(unittest.TestCase):
    def setUp(self):
        self.client = client_at("10.1.1.5")
        self.client.headers["x-real-ip"] = "192.0.2.7"

    @patch.object(Path, "read_text", return_value="192.0.2.0/24")
    def test_network(self, _):
        self.assertEqual(self.client.get("/api/hello").status_code, 403)
        self.client.headers["x-real-ip"] = "198.51.100.1"
        self.assertEqual(self.client.get("/api/hello").status_code, 200)
        direct = client_at("10.1.1.2")
        self.assertEqual(direct.get("/api/hello", headers=self.client.headers).status_code, 403)

    @patch.object(Path, "read_text", return_value="")
    def test_roles(self, _):
        user = dict(role="owner", salt="01"*16, id="sample")
        user["hash"] = digest("test-password", user["salt"])
        with patch.object(security, "read_users", return_value={"test": user}):
            for role, expected in [("reader", 403), ("editor", 403), ("owner", 204)]:
                user["role"] = role
                r = self.client.delete("/api/files/sample", auth=("test", "test-password"))
                self.assertEqual(r.status_code, expected)
            self.assertEqual(self.client.delete("/api/files/sample", auth=("test","wrong")).status_code, 401)


if __name__ == "__main__":
    unittest.main()
