#!/usr/bin/env bash
# Выключить firewall: удалить все правила DocDrop (правила самого Docker не трогаем).
cd "$(dirname "$0")" || exit 1
# Образ собирает apply.sh; здесь собираем, только если его ещё нет
docker image inspect docdrop-fw >/dev/null 2>&1 || docker build -q -t docdrop-fw . >/dev/null || exit 1
docker run --rm --privileged --net=host docdrop-fw reset
