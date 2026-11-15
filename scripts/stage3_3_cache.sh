#!/usr/bin/env bash
# Этап 3, пункт 3: микросервис работает с кешем (Redis).
# Сценарий из ДЗ 3: чтение — сначала кеш, при промахе БД и запись в кеш;
# запись — обновление в БД и инвалидация ключа кеша.
source "$(dirname "$0")/lib.sh"
header "Этап 3.3 — кеш Redis (cache-aside)" "GET метаданных: промах → БД → запись в кеш; повтор → из кеша; PATCH или DELETE → ключ удалён"

echo "cache demo" > "$TMP/cache.txt"
TOKEN=$(upload "$TMP/cache.txt" | json token)
wait_checked "$TOKEN" >/dev/null
redis_cli DEL "file:$TOKEN" >/dev/null   # начинаем с пустого кеша
echo "Загружен файл, token = $TOKEN"

echo; echo "--- 1. Первое чтение: в кеше пусто → берём из Postgres и кладём в Redis"
show "curl -s -b $TMP/jar $URL/api/files/$TOKEN | tee $TMP/r1.json"
echo; show "redis_cli GET file:$TOKEN"
show "redis_cli TTL file:$TOKEN"

echo; echo "--- 2. Второе чтение: ответ из кеша (source = cache)"
show "curl -s -b $TMP/jar $URL/api/files/$TOKEN | tee $TMP/r2.json"

echo; echo; echo "--- 3. Запись: PATCH переименовывает файл в БД и удаляет ключ кеша"
show "curl -s -b $TMP/jar -X PATCH -H 'Content-Type: application/json' -d '{\"filename\": \"new-name.txt\"}' $URL/api/files/$TOKEN"
echo
show "redis_cli EXISTS file:$TOKEN"

echo; echo "--- 4. Чтение после записи: снова из БД, уже с новым именем"
show "curl -s -b $TMP/jar $URL/api/files/$TOKEN | tee $TMP/r3.json"

echo; echo; echo "--- 5. DELETE через API тоже удаляет ключ кеша"
show "redis_cli EXISTS file:$TOKEN"
show "curl -s -o /dev/null -w 'DELETE: HTTP %{http_code}\n' -b $TMP/jar -X DELETE $URL/api/files/$TOKEN"
show "redis_cli EXISTS file:$TOKEN"
AFTER_DELETE=$(redis_cli EXISTS "file:$TOKEN")

echo; echo; echo "--- Сессии тоже живут в Redis (ключи session:*, TTL 24 ч)"
show "redis_cli --scan --pattern 'session:*' | head -3"
show "redis_cli CONFIG GET appendonly"

echo
check "1-е чтение из БД (source = db)" "grep -q '\"source\":\"db\"' $TMP/r1.json"
check "2-е чтение из кеша (source = cache)" "grep -q '\"source\":\"cache\"' $TMP/r2.json"
check "после PATCH ключа в кеше нет, чтение снова из БД" "grep -q '\"source\":\"db\"' $TMP/r3.json"
check "после PATCH читаем новое имя" "grep -q 'new-name.txt' $TMP/r3.json"
check "после DELETE ключа в кеше нет" "test '$AFTER_DELETE' = 0"
check "в Redis включён AOF" "redis_cli CONFIG GET appendonly | grep -q yes"
finish
