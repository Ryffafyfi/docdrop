#!/usr/bin/env bash
# Этап 3, пункт 1: микросервис работает с БД — insert, select, update, delete.
source "$(dirname "$0")/lib.sh"
header "Этап 3.1 — работа с БД" "api делает INSERT, SELECT, UPDATE (переименовать/продлить), DELETE в таблице files; worker тоже делает UPDATE (статус)"

echo "Тестовый документ" > "$TMP/crud.txt"

echo; echo "--- INSERT: POST /api/files"
show "upload $TMP/crud.txt | tee $TMP/up.json"
TOKEN=$(json token < "$TMP/up.json")
show "sql \"SELECT id, token, filename, size, status FROM files WHERE token = '$TOKEN'\""
INSERTED=$(sql_value "SELECT count(*) FROM files WHERE token = '$TOKEN'")
wait_checked "$TOKEN" >/dev/null

echo "--- SELECT: GET /api/files (список файлов своей сессии)"
show "curl -s -b $TMP/jar $URL/api/files | tee $TMP/list.json"

echo; echo; echo "--- UPDATE: PATCH /api/files/{token} — переименовать и продлить на 1 час"
show "curl -s -b $TMP/jar -X PATCH -H 'Content-Type: application/json' -d '{\"filename\": \"renamed.txt\", \"extend\": true}' $URL/api/files/$TOKEN"
echo
show "sql \"SELECT filename, status, expires_at - created_at AS lifetime FROM files WHERE token = '$TOKEN'\""
NEW_NAME=$(sql_value "SELECT filename FROM files WHERE token = '$TOKEN'")
HOURS=$(sql_value "SELECT round(extract(epoch FROM expires_at - created_at) / 3600) FROM files WHERE token = '$TOKEN'")
STATUS=$(sql_value "SELECT status FROM files WHERE token = '$TOKEN'")

echo "--- DELETE: DELETE /api/files/{token}"
show "curl -s -o /dev/null -w 'HTTP %{http_code}\n' -b $TMP/jar -X DELETE $URL/api/files/$TOKEN"
show "sql \"SELECT count(*) FROM files WHERE token = '$TOKEN'\""

echo
check "INSERT: строка появилась в таблице files" "test '$INSERTED' = 1"
check "SELECT: файл есть в списке своей сессии" "grep -q '$TOKEN' $TMP/list.json"
check "UPDATE (api): имя стало renamed.txt" "test '$NEW_NAME' = renamed.txt"
check "UPDATE (api): срок жизни продлён с 1 до 2 часов" "test '$HOURS' = 2"
check "UPDATE (worker): статус pending → clean" "test '$STATUS' = clean"
check "DELETE: строки больше нет" "test \$(sql_value \"SELECT count(*) FROM files WHERE token = '$TOKEN'\") = 0"
check "после удаления ссылка отдаёт 404" "test \$(code $URL/$TOKEN) = 404"
finish
