#!/usr/bin/env bash
# Этап 3, пункт 4: микросервис публикует и потребляет сообщения через брокер (RabbitMQ).
source "$(dirname "$0")/lib.sh"
header "Этап 3.4 — брокер RabbitMQ" "api публикует file_uploaded в очередь files, worker потребляет и ставит статус"

show "docker compose exec -T rabbit-1 rabbitmqctl -q list_queues name type messages consumers"

printf 'pdf-like content' > "$TMP/report.pdf"
printf 'MZ fake program' > "$TMP/virus.exe"
echo; echo "--- Публикация: загружаем два файла (api отправляет событие file_uploaded)"
show "upload $TMP/report.pdf | tee $TMP/a.json"; echo
show "upload $TMP/virus.exe | tee $TMP/b.json"; echo
A=$(json token < "$TMP/a.json"); B=$(json token < "$TMP/b.json")

echo; echo "--- Потребление: worker проверяет файлы и меняет статус"
STATUS_A=$(wait_checked "$A"); STATUS_B=$(wait_checked "$B")
echo "report.pdf → $STATUS_A"
echo "virus.exe  → $STATUS_B"
show "docker compose logs --since 30s worker-1 2>&1 | grep file_uploaded; docker compose logs --since 30s worker-2 2>&1 | grep file_uploaded"
show "sql \"SELECT id, type, payload->>'worker' AS worker, payload->>'result' AS result FROM events WHERE payload->>'token' IN ('$A', '$B') ORDER BY id\""

echo "--- Скачивание тоже порождает событие: file_downloaded → счётчик +1"
show "curl -s -o /dev/null -w 'HTTP %{http_code}\n' $URL/$A"
sleep 2
show "sql \"SELECT filename, status, downloads FROM files WHERE token = '$A'\""

echo
check "report.pdf прошёл проверку (clean)" "test '$STATUS_A' = clean"
check "virus.exe отклонён (rejected)" "test '$STATUS_B' = rejected"
check "события записаны в таблицу events" "test \$(sql_value \"SELECT count(*) FROM events WHERE payload->>'token' IN ('$A', '$B')\") -ge 2"
check "счётчик скачиваний увеличился" "test \$(sql_value \"SELECT downloads FROM files WHERE token = '$A'\") -ge 1"
check "очередь files — quorum, у неё 2 потребителя" "docker compose exec -T rabbit-1 rabbitmqctl -q list_queues name type consumers | grep -E '^files\s+quorum\s+2'"
finish
