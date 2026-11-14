#!/bin/bash
# Выполняется один раз — при самом первом создании БД на primary.
# Создаёт пользователя для репликации и разрешает ему подключаться из back-net.
set -e

psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<SQL
CREATE ROLE replicator WITH REPLICATION LOGIN PASSWORD '$REPLICATION_PASSWORD';
SQL

echo "host replication replicator 10.1.2.0/28 scram-sha-256" >> "$PGDATA/pg_hba.conf"
