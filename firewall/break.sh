#!/usr/bin/env bash
# Снять одно легитимное правило, чтобы увидеть ошибки. Пример: firewall/break.sh api redis
[ $# -eq 2 ] || { echo "использование: $0 ОТКУДА КУДА   (например: api redis)"; exit 1; }
cd "$(dirname "$0")" || exit 1
# Образ собирает apply.sh; здесь собираем, только если его ещё нет
docker image inspect docdrop-fw >/dev/null 2>&1 || docker build -q -t docdrop-fw . >/dev/null || exit 1
docker run --rm --privileged --net=host docdrop-fw break "$1" "$2"
