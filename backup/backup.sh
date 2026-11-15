#!/usr/bin/env bash
# Резервная копия БД: pg_dump в сжатом формате (-Fc) → backups/docdrop_ГГГГММДД_ЧЧММСС.dump
# Храним 7 последних копий (политика из семинара 5: ежедневная копия, хранение неделю).
cd "$(dirname "$0")/.." || exit 1
set -a; . ./.env; set +a

# Дамп снимаем с того узла, который сейчас primary (после failover это может быть pg-standby)
for node in pg-primary pg-standby; do
  if [ "$(docker exec "$node" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc 'SELECT pg_is_in_recovery()' 2>/dev/null)" = f ]; then
    PRIMARY=$node
  fi
done
[ -n "$PRIMARY" ] || { echo "Не найден работающий primary"; exit 1; }

mkdir -p backups
FILE="backups/docdrop_$(date +%Y%m%d_%H%M%S).dump"
docker exec "$PRIMARY" pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc > "$FILE" || { rm -f "$FILE"; exit 1; }
echo "Бэкап снят с $PRIMARY: $FILE ($(du -h "$FILE" | cut -f1))"

# Ротация: удаляем всё, кроме 7 самых новых
ls -t backups/docdrop_*.dump | tail -n +8 | xargs rm -f
