#!/bin/bash
# Узлы RabbitMQ доверяют друг другу, только если у них одинаковый erlang cookie.
# Кладём cookie из .env в файл и запускаем стандартный entrypoint образа.
set -e
echo -n "$ERLANG_COOKIE" > /var/lib/rabbitmq/.erlang.cookie
chmod 600 /var/lib/rabbitmq/.erlang.cookie
chown rabbitmq:rabbitmq /var/lib/rabbitmq/.erlang.cookie

# Настройки кластера (список узлов) — из rabbitmq/rabbitmq.conf
cp /rabbitmq/rabbitmq.conf /etc/rabbitmq/conf.d/20-docdrop.conf

rabbitmq-plugins enable --offline rabbitmq_prometheus
exec docker-entrypoint.sh rabbitmq-server
