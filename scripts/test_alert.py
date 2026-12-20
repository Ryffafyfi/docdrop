"""Записываю отмеченный тестовый сбой без отключения приложения."""
from datetime import datetime, timezone
import json
from logs import LOGS, record

stamp = datetime.now(timezone.utc).isoformat()
event = record(f"api-demo | {stamp} TEST API_FAILURE status=503", {"api-demo"})
LOGS.mkdir(parents=True, exist_ok=True)
with (LOGS / "test.ndjson").open("a", encoding="utf8") as out:
    print(json.dumps(event), file=out)
print("TEST", event["event_id"])
