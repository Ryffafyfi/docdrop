#!/usr/bin/env bash
# Вернуть исходную схему Postgres после failover: pg-primary — primary, pg-standby — standby.
# Данные не теряем: берём их у того узла, который сейчас primary.
source "$(dirname "$0")/lib.sh"

# Пересоздать узел с пустым каталогом данных: entrypoint сам склонирует текущий primary
reclone() {
  echo "→ пересоздаю $1 как реплику текущего primary"
  docker compose rm -sf "$1" >/dev/null 2>&1
  docker volume rm -f "docdrop_$1-data" >/dev/null
  docker compose up -d --no-deps "$1" 2>&1 | grep -v -E '^\s*$' | tail -1
  for _ in $(seq 1 60); do
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null)" = healthy ] && return 0
    sleep 1
  done
  echo "$1 не стал healthy"; return 1
}

CURRENT=$(pg_primary) || { echo "Нет ни одного primary — восстановите БД из бэкапа (backup/restore.sh)"; exit 1; }
echo "Сейчас primary: $CURRENT"

if [ "$CURRENT" = pg-standby ]; then
  # 1. Старые данные pg-primary отстали — выбрасываем и клонируем его с нового primary
  reclone pg-primary || exit 1
  # 2. Плановое переключение: корректная остановка (успевает передать весь WAL реплике) и promote
  echo "→ плановое переключение: останавливаю pg-standby, повышаю pg-primary"
  docker compose stop pg-standby >/dev/null 2>&1
  docker exec pg-primary psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "SELECT pg_promote()" >/dev/null
fi

# 3. pg-standby — снова реплика pg-primary
reclone pg-standby || exit 1

echo
for node in pg-primary pg-standby; do
  printf '%-11s %s\n' "$node" "$(docker exec "$node" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc \
    "SELECT CASE WHEN pg_is_in_recovery() THEN 'standby' ELSE 'PRIMARY' END")"
done
docker exec pg-primary psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SELECT client_addr, state FROM pg_stat_replication"
rm -rf "$TMP"
