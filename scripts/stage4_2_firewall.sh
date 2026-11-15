#!/usr/bin/env bash
# Этап 4, пункт 2: есть система безопасности, которая контролирует сетевую связь между компонентами.
source "$(dirname "$0")/lib.sh"
header "Этап 4.2 — firewall" "iptables (цепочка DOCDROP в DOCKER-USER) решает, какие контейнеры могут соединяться"

echo; echo "--- Без firewall: worker-1 может открыть соединение с api-1:8000 (хотя ему это не нужно)"
show "firewall/reset.sh"
show "firewall/probe.sh worker-1 api-1 8000"
BEFORE=$?

echo; echo "--- С firewall: то же соединение запрещено"
show "firewall/apply.sh"
show "firewall/probe.sh worker-1 api-1 8000"
AFTER=$?
show "docker run --rm --privileged --net=host docdrop-fw show | head -4"

echo
check "без firewall соединение проходит" "test $BEFORE = 0"
check "с firewall соединение не проходит" "test $AFTER = 1"
check "цепочка DOCDROP подключена первой строкой DOCKER-USER" "firewall/show.sh | sed -n 4p | grep -q DOCDROP"
check "сайт работает при включённом firewall" "test \$(code $URL/api/files) = 200"
finish
