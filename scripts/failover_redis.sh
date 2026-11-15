#!/usr/bin/env bash
# Известный риск этапа 5: Redis без резервирования. Что будет, если он упадёт?
# Ожидание: страницы с сессией отвечают 503, ссылки на скачивание работают; после перезапуска
# сессии на месте (AOF), пользователь не теряет свои файлы.
source "$(dirname "$0")/lib.sh"
header "Этап 5 — отказ Redis (компонент без резервирования)" "сессии недоступны, скачивание по ссылке работает; после рестарта сессии сохранились (AOF)"

echo "файл для проверки" > "$TMP/r.txt"
TOKEN=$(upload "$TMP/r.txt" | json token)
wait_checked "$TOKEN" >/dev/null

echo; echo "--- 1. Redis падает"
show "docker kill redis"
show "curl -s -b $TMP/jar -w ' HTTP %{http_code}\n' $URL/api/files"
DOWN_LIST=$(code -b "$TMP/jar" "$URL/api/files")
show "code $URL/$TOKEN; echo '  ← скачивание по ссылке без Redis'"
DOWN_LINK=$(code "$URL/$TOKEN")

echo; echo "--- 2. Redis поднимается (в проде это сделала бы restart-политика или дежурный)"
T0=$(now)
show "docker start redis"
until [ "$(code -b "$TMP/jar" "$URL/api/files")" = 200 ]; do sleep 0.2; done
T1=$(now)
echo "  >>> Время восстановления Redis: $(elapsed "$T0" "$T1") с (от docker start до первого успешного запроса) <<<"

echo; echo "--- 3. Та же cookie снова работает: сессия пережила перезапуск благодаря AOF"
show "curl -s -b $TMP/jar $URL/api/files | python3 -c \"import sys, json; print([f['filename'] for f in json.load(sys.stdin)['files']])\""

echo
check "без Redis список файлов отвечает 503" "test '$DOWN_LIST' = 503"
check "без Redis ссылка на скачивание работает" "test '$DOWN_LINK' = 200"
check "после рестарта сессия жива, файл в списке" "curl -s -b $TMP/jar $URL/api/files | grep -q $TOKEN"
finish
