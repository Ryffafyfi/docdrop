"""Мост Wi-Fi → локальный nginx. TLS завершается только в nginx."""
import asyncio
import sys
import ipaddress
from pathlib import Path

interface = ipaddress.IPv4Interface(sys.argv[1])
host = str(interface.ip)
if not interface.network.is_private or interface.network.prefixlen < 16:
    sys.exit("Нужна частная локальная сеть /16 или меньше по размеру")
port, upstream = map(int, sys.argv[2:4])
origin = Path("private/auth/wifi.txt")


async def copy(reader, writer):
    while chunk := await asyncio.wait_for(reader.read(65536), 45):
        writer.write(chunk)
        await writer.drain()


async def serve(reader, writer):
    ip, src = writer.get_extra_info("peername")
    writers = [writer]
    tasks = []
    try:
        if ipaddress.IPv4Address(ip) not in interface.network:
            return
        remote, nginx = await asyncio.open_connection("127.0.0.1", upstream)
        writers.append(nginx)
        nginx.write(f"PROXY TCP4 {ip} {host} {src} {port}\r\n".encode("ascii"))
        tasks = [asyncio.create_task(copy(reader, nginx)), asyncio.create_task(copy(remote, writer))]
        await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    except OSError:
        pass
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        for stream in writers:
            stream.close()


async def main():
    async with await asyncio.start_server(serve, host, port) as server:
        origin.write_text(f"https://{host}:{port}", encoding="ascii")
        print(origin.read_text(), flush=True)
        try:
            while origin.exists():
                await asyncio.sleep(1)
        finally:
            origin.unlink(missing_ok=True)


try:
    asyncio.run(main())
except KeyboardInterrupt:
    pass
