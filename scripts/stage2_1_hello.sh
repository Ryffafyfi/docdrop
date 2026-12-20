#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
header "Проверка API" "Проверяю ответы обеих копий через HAProxy"

for i in 1 2 3 4; do
  curl -fsS "$URL/api/hello" > "$TMP/hello-$i.json" || FAILED=1
  cat "$TMP/hello-$i.json"
  echo
done

check "Все ответы содержат приветствие" "test \$(grep -l 'Hello from DocDrop API' $TMP/hello-*.json | wc -l) -eq 4"
for instance in api-1 api-2; do
  check "Получил ответ $instance" "grep -q '$instance' $TMP/hello-*.json"
done
finish
