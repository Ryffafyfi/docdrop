#!/usr/bin/env bash
# Этап 4, пункт 5: при запрете нужного легитимного правила система выдаёт ошибки.
source "$(dirname "$0")/lib.sh"
header "Этап 4.5 — снимаем легитимное правило" "убираем api → redis: страницы с сессией падают с 503, после возврата правила всё работает"

firewall/apply.sh >/dev/null
echo "ссылка на скачивание" > "$TMP/link.txt"
TOKEN=$(upload "$TMP/link.txt" | json token)
wait_checked "$TOKEN" >/dev/null

echo; echo "--- Было: всё работает"
show "curl -s -b $TMP/jar -w ' HTTP %{http_code}\n' $URL/api/files | cut -c1-120"

echo; echo "--- Снимаем правило api → redis"
show "firewall/break.sh api redis"
show "curl -s -b $TMP/jar -w ' HTTP %{http_code}\n' $URL/api/files"
BROKEN=$(code -b "$TMP/jar" "$URL/api/files")
show "docker logs --since 20s api-1 2>&1 | grep -m2 'Redis недоступен' | cut -c1-150"
echo "Скачивание по ссылке не использует Redis — оно продолжает работать:"
show "code $URL/$TOKEN; echo"
LINK=$(code "$URL/$TOKEN")
show "firewall/show.sh | grep 'ЗАПРЕЩЕНО api-.* → redis:6379' | tail -n 2"

echo; echo "--- Возвращаем правило"
show "firewall/fix.sh"
show "curl -s -b $TMP/jar -w ' HTTP %{http_code}\n' $URL/api/files | cut -c1-120"
FIXED=$(code -b "$TMP/jar" "$URL/api/files")

echo
check "без правила api → redis сайт отвечает 503 (ошибка)" "test '$BROKEN' = 503"
check "ссылка на скачивание при этом работает" "test '$LINK' = 200"
check "после fix.sh снова 200" "test '$FIXED' = 200"
finish
