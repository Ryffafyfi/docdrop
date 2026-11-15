#!/usr/bin/env bash
# Этап 5, пункт 1: отказоустойчивая работа СУБД.
# Работа с master → некорректное завершение master (docker kill) → переключение на standby.
# В конце возвращаем исходную схему (scripts/pg_reset.sh).
source "$(dirname "$0")/lib.sh"
header "Этап 5.1 — failover PostgreSQL" "kill primary → promote standby → приложение пишет и читает дальше; измеряем простой"

roles() {
  for node in pg-primary pg-standby; do
    role=$(docker exec "$node" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc \
      "SELECT CASE WHEN pg_is_in_recovery() THEN 'standby' ELSE 'PRIMARY' END" 2>/dev/null) || role="НЕ РАБОТАЕТ"
    printf '  %-11s %s\n' "$node" "$role"
  done
}

echo; echo "--- 1. Исходное состояние: роли узлов и репликация"
show "roles"
show "sql 'SELECT client_addr, state, sync_state FROM pg_stat_replication'"

echo "--- 2. Работа с master: загружаем файл"
echo "загружен до аварии" > "$TMP/before.txt"
show "upload $TMP/before.txt | tee $TMP/before.json"; echo
BEFORE=$(json token < "$TMP/before.json")
wait_checked "$BEFORE" >/dev/null

echo; echo "--- 3. Авария: docker kill pg-primary (SIGKILL — без корректного завершения)"
echo "после аварии" > "$TMP/after.txt"
T0=$(now)
show "docker kill pg-primary"
show "curl -s -b $TMP/jar -F file=@$TMP/after.txt -w ' HTTP %{http_code}\n' $URL/api/files"

echo; echo "--- 4. Переключение: повышаем standby до primary"
show "docker exec pg-standby psql -U $POSTGRES_USER -d $POSTGRES_DB -c 'SELECT pg_promote()'"

echo "--- 5. Ждём первую успешную загрузку: клиент сам находит новый primary (target_session_attrs=read-write)"
ATTEMPTS=0
until [ "$(code -b "$TMP/jar" -F "file=@$TMP/after.txt" "$URL/api/files")" = 201 ]; do
  ATTEMPTS=$((ATTEMPTS + 1)); [ $ATTEMPTS -gt 120 ] && break
  sleep 0.5
done
T1=$(now)
DOWNTIME=$(elapsed "$T0" "$T1")
show "roles"

echo; echo "--- 6. Чтение: файл, загруженный до аварии, скачивается с нового primary"
show "curl -s $URL/$BEFORE"
show "curl -s -b $TMP/jar $URL/api/files | python3 -c \"import sys, json; print([f['filename'] for f in json.load(sys.stdin)['files']])\""
READ_OK=$(code "$URL/$BEFORE")
NEW_PRIMARY=$(pg_primary)

echo
echo "  >>> Время простоя записи: $DOWNTIME с (от docker kill до первой успешной загрузки) <<<"

echo; echo "--- 7. Возвращаем исходную схему (pg_reset.sh)"
show "scripts/pg_reset.sh"
show "curl -s $URL/$BEFORE"

echo
check "после аварии primary стал pg-standby" "test '$NEW_PRIMARY' = pg-standby"
check "загрузка снова работает (простой $DOWNTIME с)" "test $ATTEMPTS -le 120"
check "файл, загруженный до аварии, читается" "test '$READ_OK' = 200"
check "после pg_reset.sh: pg-primary снова PRIMARY" "test \$(pg_primary) = pg-primary"
check "после pg_reset.sh: репликация streaming" "sql_value 'SELECT state FROM pg_stat_replication' | grep -q streaming"
check "данные сохранились после возврата схемы" "test \$(code $URL/$BEFORE) = 200"
finish
