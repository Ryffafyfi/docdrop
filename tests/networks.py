"""Проверяю реальные подключения контейнеров и изоляцию сетей Docker."""
import json
import subprocess


def docker(*args):
    return subprocess.check_output(["docker", *args], text=True, encoding="utf8")


config = json.loads(docker("compose", "config", "--format", "json"))
ids = docker("compose", "ps", "-q").split()
if not ids:
    raise SystemExit("Start the Compose project first")

services = {}
for item in json.loads(docker("inspect", *ids)):
    name = item["Config"]["Labels"]["com.docker.compose.service"]
    services[name] = set(item["NetworkSettings"]["Networks"])

for key, internal in [("front-net", False), ("back-net", True), ("obs", True)]:
    network = config["networks"][key]["name"]
    info = json.loads(docker("network", "inspect", network))[0]
    expected = {name for name, spec in config["services"].items() if key in spec["networks"]}
    actual = {name for name, nets in services.items() if network in nets}
    subnet = info["IPAM"]["Config"][0]["Subnet"]
    print(key, subnet, sorted(actual))
    assert actual == expected, (key, "missing", expected - actual, "extra", actual - expected)
    assert info["Internal"] == internal, key
    if key != "obs":
        assert subnet == config["networks"][key]["ipam"]["config"][0]["subnet"]
    if key == "front-net":
        assert {"frontend", "haproxy", "api-1", "api-2"} <= actual
        assert not any(s.startswith(("pg-", "redis", "rabbit-", "worker-")) for s in actual)
    if key == "back-net":
        assert not {"frontend", "haproxy", "grafana"} & actual
        assert {"pg-primary", "pg-standby", "redis", "rabbit-1", "worker-1"} <= actual
