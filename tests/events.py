"""Проверяю реальные источники в Elasticsearch после демонстрации двух уведомлений."""
import json
import subprocess
from metrics import get

compose = ["docker", "compose"]


def fetch(service, url, body=None):
    cmd = compose + ["exec", "-T", service, "curl", "-fsS", url]
    if body:
        cmd.extend(["-H", "Content-Type: application/json", "-d", "@-"])
    return json.loads(subprocess.check_output(cmd, input=json.dumps(body).encode()))


services = set(subprocess.check_output(compose + ["config", "--services"], text=True).split())
result = fetch("elasticsearch", "http://localhost:9200/docdrop-*/_search", {
    "size": 0,
    "aggs": {
        "component": {"terms": {"field": "component.keyword", "size": 50}},
        "recent": {
            "filter": {"range": {"@timestamp": {"gte": "now-10m", "lte": "now"}}},
            "aggs": {"severity": {"terms": {"field": "severity.keyword"}}},
        },
    },
})
buckets = result["aggregations"]
sources = {item["key"] for item in buckets["component"]["buckets"]}
levels = {item["key"]: item["doc_count"] for item in buckets["recent"]["severity"]["buckets"]}
print("Sources", len(services & sources), "missing", sorted(services - sources), "last 10m", levels)
assert not services - sources
assert levels.get("warning") and levels.get("alert"), "Repeat both checks within 10 minutes"
status = fetch("kibana", "http://localhost:5601/api/status")["status"]["overall"]["level"]
print("Kibana", status)
assert status == "available"
source = get("datasources/uid/events")
assert source["type"] == "elasticsearch" and source["url"].rstrip("/") == "http://elasticsearch:9200"
print("Grafana", source["type"])
notes = subprocess.check_output(compose + ["logs", "--no-color", "--since", "10m", "logstash"])
for level in ("warning", "alert"):
    assert ("NOTIFY " + level).encode() in notes
    print("NOTIFY", level, "OK")
