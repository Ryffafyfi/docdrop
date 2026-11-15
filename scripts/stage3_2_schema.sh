#!/usr/bin/env bash
# Этап 3, пункт 2: есть SQL-файл создания схемы БД.
source "$(dirname "$0")/lib.sh"
header "Этап 3.2 — SQL-схема" "db/init.sql создаёт таблицы files и events при первом старте Postgres"

show "grep -E '^(CREATE|    [a-z_]+ )' db/init.sql"
show "grep init.sql docker-compose.yml"
show "sql '\\d files'"
show "sql '\\d events'"

echo
check "файл db/init.sql существует" "test -f db/init.sql"
check "таблица files создана" "sql_value \"SELECT to_regclass('files')\" | grep -q files"
check "таблица events создана" "sql_value \"SELECT to_regclass('events')\" | grep -q events"
finish
