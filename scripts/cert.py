"""Выпуск локального сертификата. Запуск из корня проекта."""
from pathlib import Path
import shutil
import subprocess
import os

openssl = shutil.which("openssl") or r"C:\Program Files\Git\usr\bin\openssl.exe"
tls = Path("private/tls")
tls.mkdir(parents=True, exist_ok=True)
os.umask(0o077)
key, cert = tls / "key.tmp", tls / "site.crt"
subprocess.run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                "-days", "30", "-subj", "/CN=localhost",
                "-addext", "subjectAltName=DNS:localhost,IP:127.0.0.1",
                "-keyout", str(key), "-out", str(cert)], check=True)
key.write_bytes(cert.read_bytes() + key.read_bytes())
key.replace(tls / "site.pem")
print("Certificate:", cert)
