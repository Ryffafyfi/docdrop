#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
header "Отказ API и worker" "Проверяю работу второй пары после исключения первой из пула"

wait_healthy || { echo "Для проверки нужны обе пары API и worker"; exit 1; }
for i in 1 2; do
  curl -fsS "$URL/api/hello" || exit 1
  echo
done

restore_pair() {
  docker compose start api-1 worker-1 && wait_healthy
}

trap 'restore_pair' EXIT
trap 'exit 130' INT TERM
docker compose stop api-1 worker-1 || exit 1
sleep 6  # Два интервала проверки HAProxy с запасом.

for i in 1 2 3; do
  check "Запрос $i обработал api-2" "curl -fsS $URL/api/hello | grep -q api-2"
done

echo "проверка второй копии" > "$TMP/solo.txt"
TOKEN=$(upload "$TMP/solo.txt" | json token) || exit 1
STATUS=$(wait_checked "$TOKEN")
WORKER=$(sql_value "SELECT payload->>'worker' FROM events WHERE payload->>'token' = '$TOKEN' AND type = 'file_uploaded'")
check "Файл проверен" "test '$STATUS' = clean"
check "Сообщение обработал worker-2" "test '$WORKER' = worker-2"

restore_pair || exit 1
trap - EXIT INT TERM
docker compose ps api-1 api-2 worker-1 worker-2
finish
