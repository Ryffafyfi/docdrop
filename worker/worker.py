"""DocDrop worker — фоновая проверка файлов.

Читает quorum-очередь files в RabbitMQ:
  file_uploaded   → проверить расширение и размер, посчитать SHA-256, поставить clean или rejected;
  file_downloaded → увеличить счётчик скачиваний;
  любое событие   → записать в таблицу events.
Сообщение подтверждается (ack) только после коммита в БД. Если worker упадёт
посреди обработки, брокер отдаст это сообщение другому worker'у.
"""
import hashlib
import json
import os
import pathlib
import random
import socket
import time

import pika
import psycopg
import redis
from psycopg.types.json import Jsonb

INSTANCE = socket.gethostname()  # worker-1 или worker-2
QUEUE = "files"
ALLOWED_EXTENSIONS = {".pdf", ".docx", ".txt", ".png", ".jpg"}
MAX_SIZE = 5 * 1024 * 1024

DATABASE_URL = os.environ["DATABASE_URL"]
cache = redis.Redis.from_url(os.environ["REDIS_URL"], socket_timeout=2, socket_connect_timeout=2)
credentials = pika.PlainCredentials(os.environ["RABBITMQ_USER"], os.environ["RABBITMQ_PASSWORD"])
# heartbeat=5: если узел брокера умер, worker заметит это за ~10 секунд и переподключится
RABBIT_NODES = [
    pika.ConnectionParameters(host=host, credentials=credentials, heartbeat=5)
    for host in os.environ["RABBITMQ_HOSTS"].split(",")
]
random.shuffle(RABBIT_NODES)  # перемешиваем, чтобы worker'ы подключались к разным узлам кластера


def connect_to_broker():
    """Подключиться к первому живому узлу кластера RabbitMQ."""
    for node in RABBIT_NODES:
        try:
            return pika.BlockingConnection(node)
        except Exception as error:  # узел недоступен (или его имя уже не резолвится) — пробуем следующий
            last_error = error
    raise last_error


def check_file(conn, token):
    row = conn.execute("SELECT filename, size, content FROM files WHERE token = %s", (token,)).fetchone()
    if row is None:
        return "файл уже удалён"
    filename, size, content = row
    extension = os.path.splitext(filename)[1].lower()
    is_ok = extension in ALLOWED_EXTENSIONS and 0 < size <= MAX_SIZE
    status = "clean" if is_ok else "rejected"
    sha256 = hashlib.sha256(content).hexdigest()
    conn.execute("UPDATE files SET status = %s, sha256 = %s WHERE token = %s", (status, sha256, token))
    return status


def count_download(conn, token):
    conn.execute("UPDATE files SET downloads = downloads + 1 WHERE token = %s", (token,))
    return "скачиваний +1"


def handle(event):
    with psycopg.connect(DATABASE_URL) as conn:  # одна транзакция на событие
        if event["type"] == "file_uploaded":
            result = check_file(conn, event["token"])
        elif event["type"] == "file_downloaded":
            result = count_download(conn, event["token"])
        else:
            result = "записано в журнал"
        payload = {**event, "worker": INSTANCE, "result": result}
        conn.execute("INSERT INTO events (type, payload) VALUES (%s, %s)", (event["type"], Jsonb(payload)))
    # Статус или счётчик изменились → метаданные в кеше устарели, удаляем ключ
    try:
        cache.delete(f"file:{event['token']}")
    except redis.RedisError:
        print(f"[{INSTANCE}] Redis недоступен, ключ кеша истечёт сам через 60 с")
    print(f"[{INSTANCE}] {event['type']}: {result}")


def on_message(channel, method, properties, body):
    try:
        event = json.loads(body)
    except ValueError:
        print(f"[{INSTANCE}] битое сообщение, выбрасываю")
        channel.basic_reject(method.delivery_tag, requeue=False)
        return
    handle(event)  # если здесь ошибка (например, БД недоступна) — ack не будет
    channel.basic_ack(method.delivery_tag)
    processed.inc()


from prometheus_client import Counter, start_http_server

processed = Counter("docdrop_processed", "Acknowledged messages")
reconnects = Counter("docdrop_reconnects", "Worker reconnect attempts")


def main():
    start_http_server(9101)
    # Бесконечный цикл переподключения: брокер или узел кластера может упасть в любой момент
    while True:
        try:
            connection = connect_to_broker()
            channel = connection.channel()
            channel.queue_declare(QUEUE, durable=True, arguments={"x-queue-type": "quorum"})
            channel.basic_qos(prefetch_count=1)  # по одному сообщению: два worker'а делят работу поровну
            channel.basic_consume(QUEUE, on_message)
            print(f"[{INSTANCE}] подключён к {connection._impl.params.host}, жду сообщений")
            while True:
                connection.process_data_events(time_limit=5)
                pathlib.Path("/tmp/alive").touch()  # отметка для healthcheck: worker жив и подключён
        except Exception as error:
            # Неподтверждённое сообщение вернётся в очередь, когда соединение закроется
            print(f"[{INSTANCE}] ошибка: {type(error).__name__}; переподключаюсь через 2 с")
            reconnects.inc()
            time.sleep(2)


if __name__ == "__main__":
    main()
