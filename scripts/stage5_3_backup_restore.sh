#!/usr/bin/env bash
# Этап 5, пункт 3: резервное копирование и восстановление СУБД.
# Загружаем файл → бэкап → удаляем файл → восстанавливаем → файл снова скачивается.
source "$(dirname "$0")/lib.sh"
header "Этап 5.3 — бэкап и восстановление" "pg_dump → удаление данных → pg_restore → данные вернулись"

echo "важный договор" > "$TMP/contract.txt"
echo; echo "--- 1. Загружаем файл"
TOKEN=$(upload "$TMP/contract.txt" | json token)
wait_checked "$TOKEN" >/dev/null
show "curl -s $URL/$TOKEN"
SHA_BEFORE=$(curl -s "$URL/$TOKEN" | shasum -a 256 | cut -d' ' -f1)

echo; echo "--- 2. Резервная копия"
show "backup/backup.sh"
show "ls -lh backups/ | tail -n 3"
DUMP=$(ls -t backups/docdrop_*.dump | head -1)

echo; echo "--- 3. «Авария»: файл удалён"
show "curl -s -o /dev/null -w 'DELETE → HTTP %{http_code}\n' -b $TMP/jar -X DELETE $URL/api/files/$TOKEN"
show "code $URL/$TOKEN; echo '  ← скачивание после удаления'"
GONE=$(code "$URL/$TOKEN")

echo; echo "--- 4. Восстановление из бэкапа"
T0=$(now)
show "backup/restore.sh $DUMP"
RESTORE_TIME=$(elapsed "$T0" "$(now)")
echo "  >>> Восстановление заняло $RESTORE_TIME с (размер бэкапа $(du -h "$DUMP" | cut -f1)) <<<"

echo; echo "--- 5. Файл снова скачивается, содержимое то же"
show "curl -s $URL/$TOKEN"
SHA_AFTER=$(curl -s "$URL/$TOKEN" | shasum -a 256 | cut -d' ' -f1)
echo "SHA-256 до:    $SHA_BEFORE"
echo "SHA-256 после: $SHA_AFTER"
sleep 1
show "docker exec pg-standby psql -U $POSTGRES_USER -d $POSTGRES_DB -tAc \"SELECT filename, status FROM files WHERE token = '$TOKEN'\"; echo '  ← standby получил восстановленные данные'"

echo
check "бэкап создан и не пустой" "test -s '$DUMP'"
check "после удаления ссылка отдаёт 404" "test '$GONE' = 404"
check "после восстановления ссылка отдаёт 200" "test \$(code $URL/$TOKEN) = 200"
check "содержимое совпадает (SHA-256)" "test '$SHA_BEFORE' = '$SHA_AFTER'"
check "standby тоже видит восстановленный файл" "docker exec pg-standby psql -U $POSTGRES_USER -d $POSTGRES_DB -tAc \"SELECT count(*) FROM files WHERE token = '$TOKEN'\" | grep -qx 1"
finish
