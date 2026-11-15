#!/usr/bin/env bash
# Этап 2, пункт 4: устанавливаются БД, кеш и брокер сообщений.
source "$(dirname "$0")/lib.sh"
header "Этап 2.4 — БД, кеш, брокер" "в стенде работают PostgreSQL, Redis и RabbitMQ"

show "docker exec pg-primary psql -U $POSTGRES_USER -d $POSTGRES_DB -tAc 'SELECT version()'"
show "docker exec redis redis-cli INFO server | grep redis_version"
show "docker exec redis redis-cli PING"
show "docker exec rabbit-1 rabbitmq-diagnostics -q server_version"
show "docker exec rabbit-1 rabbitmqctl -q cluster_status | sed -n '/Running Nodes/,/Versions/p'"

echo
check "PostgreSQL отвечает" "docker exec pg-primary pg_isready -U $POSTGRES_USER"
check "Redis отвечает PONG" "docker exec redis redis-cli PING | grep -q PONG"
check "RabbitMQ работает" "docker exec rabbit-1 rabbitmq-diagnostics -q check_running"
finish
