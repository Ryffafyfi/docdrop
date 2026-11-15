#!/usr/bin/env bash
# Восстановление БД из бэкапа. Без аргумента берётся самый свежий файл из backups/.
# Пример: backup/restore.sh backups/docdrop_20261115_120000.dump
cd "$(dirname "$0")/.." || exit 1
set -a; . ./.env; set +a

FILE=${1:-$(ls -t backups/docdrop_*.dump 2>/dev/null | head -1)}
[ -f "$FILE" ] || { echo "Нет файла бэкапа: $FILE"; exit 1; }

for node in pg-primary pg-standby; do
  if [ "$(docker exec "$node" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc 'SELECT pg_is_in_recovery()' 2>/dev/null)" = f ]; then
    PRIMARY=$node
  fi
done
[ -n "$PRIMARY" ] || { echo "Не найден работающий primary"; exit 1; }

echo "Восстанавливаю $FILE в $PRIMARY (standby получит данные через репликацию)"
# --clean: удалить таблицы и создать заново; --single-transaction: всё или ничего
docker exec -i "$PRIMARY" pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --single-transaction < "$FILE" \
  || { echo "Восстановление не удалось"; exit 1; }

# Кеш мог запомнить метаданные, которых в восстановленной БД уже нет (или наоборот) — чистим его
docker exec redis sh -c "redis-cli --scan --pattern 'file:*' | xargs -r redis-cli DEL" >/dev/null
echo "Готово: БД восстановлена, кеш метаданных очищен"
