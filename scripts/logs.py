"""Читаю stdout и stderr только текущего Compose-проекта."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import time

LOGS = Path("private/logs")
COMPOSE = ["docker", "compose"]


def record(line, services):
    name, sep, body = line.partition(" | ")
    component = name.strip()
    if component not in services:
        component = component.removesuffix("-1")
    if not sep or component not in services:
        return
    stamp, _, message = body.strip().partition(" ")
    if not stamp.startswith("20") or not message:
        return
    if component == "logstash" and "NOTIFY " in message:
        print("\a" + message, flush=True)
        return
    # Исключаю строки с учётными данными и маскирую ссылки.
    if re.search(r"(?i)passw|authorization|cookie|secret|bearer|api[_-]?key|token|://[^/ ]+@", message):
        message = "[redacted]"
    message = re.sub(r"(?<![\w-])[A-Za-z0-9_-]{24,}(?![\w-])", "[id]", message)
    message = re.sub(r"/(?:api/files/)?[A-Za-z0-9_-]{8}(?=[\s?\"/]|$)", "/[id]", message)
    return dict(time=stamp, component=component, message=message[:3000],
                event_id=hashlib.sha256(line.encode()).hexdigest())


def collect(once):
    services = set(subprocess.check_output(COMPOSE + ["config", "--services"], text=True).split())
    args = ["logs", "--no-color", "--timestamps", "--since", "24h" if once else "10m"]
    if not once:
        args.append("--follow")
    seen = set()
    with subprocess.Popen(COMPOSE + args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, encoding="utf8", errors="replace") as proc:
        try:
            for line in proc.stdout:
                item = record(line, services)
                if item:
                    seen.add(item["component"])
                    with (LOGS / (item["time"][:10] + ".ndjson")).open("a", encoding="utf8") as out:
                        print(json.dumps(item, ensure_ascii=False), file=out)
        finally:
            if proc.poll() is None:
                proc.terminate()
    if once:
        print("Sources:", len(seen), "No lines:", sorted(services - seen))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--once", action="store_true")
    args = parser.parse_args()
    LOGS.mkdir(parents=True, exist_ok=True)
    try:
        collect(args.once)
        while not args.once:
            time.sleep(5)
            collect(False)
    except KeyboardInterrupt:
        pass
