#!/usr/bin/env bash
# Сессии: файлы привязаны к анонимной сессии; чужая сессия их не видит, ссылка работает у всех.
source "$(dirname "$0")/lib.sh"
header "Сессии" "cookie sid (HttpOnly, SameSite=Lax); другой браузер видит пустой список и получает 404 на чужой файл, а ссылка на скачивание работает"

echo "секретный отчёт" > "$TMP/mine.txt"
echo; echo "--- Браузер А загружает файл (получает cookie sid)"
show "curl -s -i -c $TMP/jar -F file=@$TMP/mine.txt $URL/api/files | grep -iE 'set-cookie|token'"
TOKEN=$(curl -s -b "$TMP/jar" "$URL/api/files" | python3 -c "import sys, json; print(json.load(sys.stdin)['files'][0]['token'])")
wait_checked "$TOKEN" >/dev/null

echo; echo "--- Браузер Б (другие cookie) смотрит свой список — он пуст"
show "curl -s -c $TMP/jar_b -b $TMP/jar_b $URL/api/files | tee $TMP/list_b.json"
echo; echo; echo "--- Браузер Б пытается прочитать, переименовать и удалить чужой файл → 404"
show "code -b $TMP/jar_b $URL/api/files/$TOKEN; echo"
show "code -b $TMP/jar_b -X PATCH -H 'Content-Type: application/json' -d '{\"filename\":\"hacked.txt\"}' $URL/api/files/$TOKEN; echo"
show "code -b $TMP/jar_b -X DELETE $URL/api/files/$TOKEN; echo"
echo; echo "--- Но ссылку на скачивание может открыть кто угодно"
show "curl -s $URL/$TOKEN"

echo
check "cookie sid выдаётся с HttpOnly и SameSite=Lax" "curl -s -i $URL/api/files | grep -i 'set-cookie: sid=' | grep -i httponly | grep -iq 'samesite=lax'"
check "у браузера Б пустой список" "grep -q '\"files\":\[\]' $TMP/list_b.json"
check "чужой файл: GET → 404" "test \$(code -b $TMP/jar_b $URL/api/files/$TOKEN) = 404"
check "чужой файл: PATCH → 404" "test \$(code -b $TMP/jar_b -X PATCH -H 'Content-Type: application/json' -d '{\"filename\":\"x.txt\"}' $URL/api/files/$TOKEN) = 404"
check "чужой файл: DELETE → 404" "test \$(code -b $TMP/jar_b -X DELETE $URL/api/files/$TOKEN) = 404"
check "ссылка на скачивание работает без cookie" "test \$(code $URL/$TOKEN) = 200"
check "владелец по-прежнему видит файл" "curl -s -b $TMP/jar $URL/api/files | grep -q $TOKEN"
check "сессия хранится в Redis с TTL около 24 ч" "test \$(redis_cli TTL session:\$(grep sid $TMP/jar | awk '{print \$NF}')) -gt 86000"
finish
