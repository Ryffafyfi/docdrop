#!/usr/bin/env bash
# Этап 4, пункт 4: разрешённые пакеты проходят, запрещённые — нет.
source "$(dirname "$0")/lib.sh"
header "Этап 4.4 — разрешённое проходит, запрещённое нет" "проверяем TCP-соединения от имени разных контейнеров"

firewall/apply.sh >/dev/null

echo; echo "--- Разрешено правилами (должно проходить)"
ALLOWED_OK=0
for pair in "frontend haproxy 8080" "haproxy api-1 8000" "api-1 pg-primary 5432" "api-2 redis 6379" "api-1 rabbit-2 5672" \
            "worker-1 pg-primary 5432" "worker-2 rabbit-3 5672" "pg-standby pg-primary 5432" "rabbit-2 rabbit-1 25672"; do
  firewall/probe.sh $pair || ALLOWED_OK=1
done
show "code $URL/api/hello; echo '  ← сайт с ноутбука (host → frontend:443)'"

echo; echo "--- Не разрешено (должно НЕ проходить)"
DENIED_OK=0
for pair in "worker-1 api-1 8000" "redis pg-primary 5432" "api-1 rabbit-1 15672" "worker-1 redis 22" \
            "pg-primary redis 6379" "frontend 10.1.2.6 5432" "api-1 1.1.1.1 443"; do
  firewall/probe.sh $pair && DENIED_OK=1
done

echo; echo "--- Журнал запретов (dmesg, префикс DOCDROP-DENY)"
show "firewall/show.sh | grep ЗАПРЕЩЕНО | tail -n 5"
show "firewall/show.sh | grep -E 'deny-all'"

echo
check "все разрешённые соединения проходят" "test $ALLOWED_OK = 0"
check "сайт открывается с ноутбука" "test \$(code $URL/api/hello) = 200"
check "все запрещённые соединения не проходят" "test $DENIED_OK = 0"
check "запреты видны в журнале ядра" "docker run --rm --privileged --net=host docdrop-fw log | grep -q 'ЗАПРЕЩЕНО worker-1 → api-1:8000'"
finish
