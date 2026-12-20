"""Проверяю панель и источники через HTTPS Grafana."""
import base64
import json
import os
from pathlib import Path
import ssl
from urllib.parse import urlencode
from urllib.request import Request, urlopen

env = dict(line.split("=", 1) for line in Path(".env").read_text(encoding="utf8").splitlines()
           if "=" in line and not line.startswith("#"))
port = os.getenv("GRAFANA_PORT", env.get("GRAFANA_PORT", "3443"))
auth = base64.b64encode(("admin:" + env["GRAFANA_PASSWORD"]).encode()).decode()
tls = ssl.create_default_context(cafile="private/tls/site.crt")


def get(path):
    req = Request(f"https://127.0.0.1:{port}/api/" + path,
                  headers={"Authorization": "Basic " + auth})
    with urlopen(req, context=tls, timeout=15) as result:
        return json.load(result)


def query(expr):
    url = "datasources/proxy/uid/prom/api/v1/query?" + urlencode({"query": expr})
    return get(url)["data"]["result"]


if __name__ == "__main__":
    panels = get("dashboards/uid/docdrop")["dashboard"]["panels"]
    print("Panels", len(panels))
    for panel in panels:
        for target in panel["targets"]:
            if "expr" in target:
                query(target["expr"])
    targets = query("up")
    for item in targets:
        print(item["metric"]["instance"], item["value"][1])
    assert len(targets) == 15 and all(t["value"][1] == "1" for t in targets)
    for name, count in {"pg_up": 2, "nginx_up": 1, "redis_up": 1,
                        "docdrop_processed_total": 2, "docdrop_duration_seconds_count": 2,
                        "node_memory_MemAvailable_bytes": 1, 'haproxy_server_status{state="UP"}': 2,
                        "rabbitmq_build_info": 3}.items():
        values = [float(t["value"][1]) for t in query(name)]
        print(name, values)
        assert len(values) == count
        if name.endswith("_up") or name.startswith("haproxy"):
            assert all(values)
