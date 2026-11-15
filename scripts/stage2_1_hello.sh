#!/usr/bin/env bash
# Этап 2, пункт 1: микросервис возвращает сообщение-заглушку (hello-world).
source "$(dirname "$0")/lib.sh"
header "Этап 2.1 — hello-world" "GET /api/hello отвечает заглушкой; запросы через nginx уходят в обе копии api"

show "curl -s $URL/api/hello"
echo
show "for i in 1 2 3 4; do curl -s $URL/api/hello; echo; done"

echo
check "ответ содержит Hello from DocDrop API" "curl -s $URL/api/hello | grep -q 'Hello from DocDrop API'"
check "ответили обе копии: api-1 и api-2" "for i in 1 2 3 4 5 6; do curl -s $URL/api/hello; done | grep -q api-1 && for i in 1 2 3 4 5 6; do curl -s $URL/api/hello; done | grep -q api-2"
finish
