#!/bin/bash
# Обёртка над стандартным entrypoint образа postgres.
#
# Зачем: оба узла (pg-primary и pg-standby) запускаются одинаково, а роль
# определяется простым правилом:
#   каталог данных пуст И сосед (PEER_HOST) работает как primary
#     → клонируем соседа через pg_basebackup и стартуем как standby;
#   иначе → обычный старт (при пустом каталоге стандартный entrypoint сделает initdb).
# Это же правило используется в scripts/pg_reset.sh, чтобы вернуть схему после failover.
set -e

peer_is_primary() {
  PGPASSWORD="$POSTGRES_PASSWORD" PGCONNECT_TIMEOUT=3 \
    psql -h "$PEER_HOST" -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "SELECT NOT pg_is_in_recovery()" 2>/dev/null \
    | grep -q t
}

# Скрипт создания пользователя репликации выполнится только при initdb (то есть на primary).
# Копируем без права на исполнение: тогда стандартный entrypoint выполнит его через source
# (исполнять файлы, смонтированные с macOS/Windows, Docker иногда не даёт).
install -m 644 /postgres/10-replication.sh /docker-entrypoint-initdb.d/10-replication.sh

if [ ! -s "$PGDATA/PG_VERSION" ] && peer_is_primary; then
  echo "[entrypoint] каталог данных пуст, $PEER_HOST — primary: клонирую через pg_basebackup"
  mkdir -p "$PGDATA"
  chown postgres:postgres "$PGDATA"
  chmod 700 "$PGDATA"
  # -R: записать standby.signal и primary_conninfo, чтобы узел стартовал репликой
  gosu postgres env PGPASSWORD="$REPLICATION_PASSWORD" \
    pg_basebackup -h "$PEER_HOST" -U replicator -D "$PGDATA" -R -X stream
  echo "[entrypoint] клон готов, стартую как standby"
fi

exec docker-entrypoint.sh "$@"
