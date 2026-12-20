#!/usr/bin/env bash
# Общие функции для скриптов проверки. Подключение: source "$(dirname "$0")/lib.sh"
# Работает в bash 3.2 (macOS), в Linux и в Git Bash/WSL.

cd "$(dirname "$0")/.." || exit 1     # все пути — от корня репозитория
if ! python3 -c 'import sys' >/dev/null 2>&1; then
  python3() { python "$@"; }
fi
set -a; [ -f .env ] && source <(sed 's/\r$//' .env); set +a  # пароли и порт берём из .env
URL="https://localhost:${HTTPS_PORT:-8443}"
curl() {
  local login=()
  if [ -f private/demo.txt ]; then
    login=(--netrc-file "$TMP/auth.netrc")
  fi
  # Повторяю запрос только при явном отказе WAF до передачи в приложение.
  local headers result delay rc
  headers=$(mktemp "$TMP/headers.XXXXXX") || return 1
  result="$headers.body"
  command curl --cacert private/tls/site.crt "${login[@]}" -D "$headers" "$@" >"$result"
  rc=$?
  delay=$(awk 'tolower($1)=="retry-after:" {gsub(/\r/,"",$2); print $2}' "$headers")
  if { [ "$rc" = 0 ] || [ "$rc" = 22 ]; } && grep -q '^HTTP/[^ ]* 429 ' "$headers" && [[ "$delay" =~ ^([1-9]|[1-5][0-9]|60)$ ]]; then
    echo "Лимит WAF, жду $((delay + 4)) с" >&2
    sleep "$((delay + 4))"
    command curl --cacert private/tls/site.crt "${login[@]}" "$@" >"$result"
    rc=$?
  fi
  cat "$result"
  rm -f "$headers" "$result"
  return "$rc"
}
TMP=$(mktemp -d /tmp/docdrop.XXXX)     # cookie и тестовые файлы
if [ -f private/demo.txt ]; then
  awk '$1=="owner" {sub(/\r$/, "", $2); print "machine localhost login owner password " $2}' private/demo.txt > "$TMP/auth.netrc"
fi
FAILED=0

# Заголовок: какой пункт требований проверяет скрипт
header() {
  echo "=================================================================="
  echo " $1"
  echo " Проверяем: $2"
  echo " Время: $(date '+%Y-%m-%d %H:%M:%S')"
  echo "=================================================================="
}

# Показать команду и выполнить её (можно с пайпами)
show() {
  echo
  echo "\$ $1"
  eval "$1"
}

# Проверка: check "что должно быть" "команда, которая должна завершиться успешно"
check() {
  if eval "$2" >/dev/null 2>&1; then
    echo "  [ok]   $1"
  else
    echo "  [FAIL] $1"
    FAILED=1
  fi
}

# Итог крупными буквами
finish() {
  echo
  if [ "$FAILED" = 0 ]; then
    echo "  ####     ##     #####   #####"
    echo "  #   #   #  #   #       #"
    echo "  ####    ####    ####    ####"
    echo "  #       #  #        #       #"
    echo "  #       #  #   #####   #####      PASS"
  else
    echo "  #####    ##    #####   #"
    echo "  #       #  #     #     #"
    echo "  ####    ####     #     #"
    echo "  #       #  #     #     #"
    echo "  #       #  #   #####   #####      FAIL"
  fi
  rm -rf "$TMP"
  exit "$FAILED"
}

# --- HTTP ---

# Достать поле из JSON: echo '{"a":1}' | json a
json() { python3 -c "import sys, json; print(json.load(sys.stdin)['$1'])"; }

# Код ответа: code URL [доп. параметры curl]
code() { curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$@"; }

# Загрузить файл от имени «браузера» с cookie-файлом $2 (по умолчанию $TMP/jar)
upload() { curl -s --max-time 10 -b "${2:-$TMP/jar}" -c "${2:-$TMP/jar}" -F "file=@$1" "$URL/api/files"; }

# Ждать, пока worker поставит файлу статус clean/rejected (до 20 с)
wait_checked() {
  [ -n "$1" ] || { echo "нет токена"; return 1; }
  for _ in $(seq 1 40); do
    status=$(curl -s -b "${2:-$TMP/jar}" "$URL/api/files/$1" | json status 2>/dev/null)
    if [ "$status" = clean ] || [ "$status" = rejected ]; then echo "$status"; return 0; fi
    sleep 0.5
  done
  echo "timeout"; return 1
}

# --- Хранилища ---

# Какой из узлов Postgres сейчас primary (тот, что не в режиме восстановления)
pg_primary() {
  for node in pg-primary pg-standby; do
    if [ "$(docker compose exec -T "$node" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc 'SELECT pg_is_in_recovery()' 2>/dev/null)" = f ]; then
      echo "$node"; return 0
    fi
  done
  return 1
}

sql() { docker compose exec -T "$(pg_primary)" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "$1"; }
sql_value() { docker compose exec -T "$(pg_primary)" psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "$1"; }
redis_cli() { docker compose exec -T redis redis-cli "$@"; }

# Текущее время в секундах с долями (date +%s.%N на macOS не работает)
now() { python3 -c 'import time; print(time.time())'; }
elapsed() { python3 -c "print(f'{$2 - $1:.1f}')"; }

# Ждать готовности двух пар API и worker (до 3 минут)
wait_healthy() {
  for _ in $(seq 1 90); do
    if [ "$(docker compose ps --format '{{.Health}}' api-1 api-2 worker-1 worker-2 | tr -d '\r' | grep -cx healthy)" = 4 ]; then return 0; fi
    sleep 2
  done
  docker compose ps -a; return 1
}
