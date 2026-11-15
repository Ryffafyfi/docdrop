#!/usr/bin/env bash
# Этап 2, пункт 2: отдельные микросервисы для front, back и выполнения отдельных действий.
source "$(dirname "$0")/lib.sh"
header "Этап 2.2 — отдельные сервисы" "frontend (nginx), api (back) и worker (фоновая проверка) — разные контейнеры и разный код"

show "docker compose ps --format 'table {{.Name}}\t{{.Image}}\t{{.Status}}' frontend api-1 api-2 worker-1 worker-2"
show "ls frontend/ api/ worker/"
show "docker logs --tail 3 worker-1"

echo
for c in frontend api-1 api-2 worker-1 worker-2; do
  check "$c запущен и healthy" "docker inspect -f '{{.State.Health.Status}}' $c | grep -qx healthy"
done
check "front отдаёт страницу" "curl -s $URL/ | grep -q DocDrop"
check "worker слушает очередь files (2 потребителя)" "docker exec rabbit-1 rabbitmqctl -q list_queues name consumers | grep -E '^files\s+2'"
finish
