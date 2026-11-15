#!/usr/bin/env bash
# Проверить TCP-соединение от имени контейнера. Пример: firewall/probe.sh worker-1 api-1 8000
# nc запускается в сетевом пространстве контейнера ОТКУДА: тот же IP, те же правила firewall.
[ $# -eq 3 ] || { echo "использование: $0 ОТКУДА КУДА ПОРТ"; exit 2; }
cd "$(dirname "$0")" || exit 2
# Образ собирает apply.sh; здесь собираем, только если его ещё нет
docker image inspect docdrop-fw >/dev/null 2>&1 || docker build -q -t docdrop-fw . >/dev/null || exit 2
if docker run --rm --network "container:$1" --entrypoint nc docdrop-fw -z -w 3 "$2" "$3" 2>/dev/null; then
  echo "$1 → $2:$3   ПРОХОДИТ"
else
  echo "$1 → $2:$3   НЕ ПРОХОДИТ"
  exit 1
fi
