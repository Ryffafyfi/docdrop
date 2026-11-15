#!/usr/bin/env bash
# ДЗ 5: отказоустойчивость разрабатываемых сервисов (api и worker).
# Останавливаем api-1 и worker-1 → сайт отвечает (nginx шлёт всё в api-2), файлы проверяет worker-2.
source "$(dirname "$0")/lib.sh"
header "Этап 5 — failover api и worker" "останавливаем api-1 и worker-1: сайт и проверка файлов продолжают работать"

echo; echo "--- 1. До аварии: отвечают обе копии api"
show "for i in 1 2 3 4; do curl -s $URL/api/hello; echo; done"

echo; echo "--- 2. Авария: останавливаем api-1 и worker-1"
show "docker stop api-1 worker-1"
T0=$(now)   # отсчёт — с момента, когда копии уже остановлены

echo; echo "--- 3. 30 запросов подряд: все должны быть успешными"
ERRORS=0; SLOWEST=0
for i in $(seq 1 30); do
  result=$(curl -s -o /dev/null -w '%{http_code} %{time_total}' --max-time 10 "$URL/api/hello")
  [ "${result% *}" = 200 ] || ERRORS=$((ERRORS + 1))
  SLOWEST=$(python3 -c "print(max($SLOWEST, ${result#* }))")
done
echo "  ошибок: $ERRORS из 30, самый медленный ответ: ${SLOWEST} с"
show "for i in 1 2 3; do curl -s $URL/api/hello; echo; done"

echo; echo "--- 4. Загрузка и проверка файла (его обработает worker-2)"
echo "без api-1 и worker-1" > "$TMP/solo.txt"
TOKEN=$(upload "$TMP/solo.txt" | json token)
STATUS=$(wait_checked "$TOKEN")
T1=$(now)
echo "  статус: $STATUS"
show "sql \"SELECT type, payload->>'api' AS api, payload->>'worker' AS worker FROM events WHERE payload->>'token' = '$TOKEN'\""
WORKER=$(sql_value "SELECT payload->>'worker' FROM events WHERE payload->>'token' = '$TOKEN' AND type = 'file_uploaded'")

echo "  >>> Ошибок у пользователя: $ERRORS из 30; самый медленный ответ: ${SLOWEST} с; 30 запросов + проверка файла заняли $(elapsed "$T0" "$T1") с <<<"

echo; echo "--- 5. Возвращаем api-1 и worker-1"
show "docker start api-1 worker-1"
wait_healthy
show "docker compose ps --format 'table {{.Name}}\t{{.Status}}' api-1 api-2 worker-1 worker-2"

echo
check "пока api-1 остановлен, пользователь не видит ошибок" "test $ERRORS = 0"
check "файл проверен" "test '$STATUS' = clean"
check "его обработал worker-2" "test '$WORKER' = worker-2"
check "api-1 и worker-1 снова healthy" "wait_healthy"
finish
