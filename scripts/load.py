"""Короткая проверка балансировки на локальном стенде DocDrop."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json
import ssl
from time import perf_counter
from urllib.request import urlopen


def request(url):
    start = perf_counter()
    with urlopen(url, timeout=5, context=tls) as response:
        data = json.load(response)
        if response.status != 200 or data["message"] != "Hello from DocDrop API":
            raise ValueError("Unexpected response from DocDrop")
    return data["instance"], (perf_counter() - start) * 1000


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=9086)
    args = parser.parse_args()
    tls = ssl.create_default_context(cafile="private/tls/site.crt")
    url = f"https://127.0.0.1:{args.port}/api/hello"
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(request, [url] * 40))
    counts = Counter(name for name, _ in results)
    times = sorted(ms for _, ms in results)
    print(f"HTTP 200: {len(results)}/40, concurrency: 4")
    for name, count in sorted(counts.items()):
        print(name, count)
    print(f"p95: {times[37]:.1f} ms, max: {times[-1]:.1f} ms")
    if len(counts) != 2:
        raise SystemExit("Expected responses from two different API instances")
