#!/usr/bin/env bash
# Этап 5, пункт 2: отказоустойчивая работа брокера сообщений.
# Находим лидера quorum-очереди files → docker kill этого узла → кластер выбирает нового лидера →
# сообщения продолжают публиковаться и обрабатываться. В конце возвращаем узел.
source "$(dirname "$0")/lib.sh"
header "Этап 5.2 — failover RabbitMQ" "kill лидера quorum-очереди → новый лидер → файлы по-прежнему проверяются; измеряем простой"

queue_info() { docker exec "$1" rabbitmqctl -q list_queues name type leader members 2>/dev/null; }

echo; echo "--- 1. Исходное состояние: кластер из 3 узлов, у очереди files лидер и 3 реплики"
show "docker exec rabbit-1 rabbitmqctl -q cluster_status | sed -n '/Running Nodes/,/Versions/p' | grep rabbit@"
show "queue_info rabbit-1"
LEADER=$(queue_info rabbit-1 | awk '$1 == "files" {print $3}' | cut -d@ -f2)
SURVIVOR=$(for n in rabbit-1 rabbit-2 rabbit-3; do [ "$n" != "$LEADER" ] && echo "$n"; done | head -1)
echo "Лидер очереди: $LEADER"

echo; echo "--- 2. Работа до аварии: файл загружается и проверяется worker'ом"
echo "до аварии брокера" > "$TMP/before.txt"
TOKEN=$(upload "$TMP/before.txt" | json token)
show "wait_checked $TOKEN"

echo; echo "--- 3. Авария: docker kill $LEADER (лидер очереди)"
echo "после аварии брокера" > "$TMP/after.txt"
T0=$(now)
show "docker kill $LEADER"

echo; echo "--- 4. Загружаем файл, пока он не будет принят и проверен"
UPLOAD_TRIES=0
until AFTER=$(upload "$TMP/after.txt" | json token 2>/dev/null) && [ -n "$AFTER" ]; do
  UPLOAD_TRIES=$((UPLOAD_TRIES + 1)); [ $UPLOAD_TRIES -gt 60 ] && break
  sleep 0.5
done
STATUS_AFTER=$(wait_checked "$AFTER")
T1=$(now)
DOWNTIME=$(elapsed "$T0" "$T1")
echo "Файл после аварии: $STATUS_AFTER (неудачных попыток загрузки: $UPLOAD_TRIES)"

echo; echo "--- 5. Кластер выбрал нового лидера (смотрим с выжившего узла $SURVIVOR)"
show "queue_info $SURVIVOR"
NEW_LEADER=$(queue_info "$SURVIVOR" | awk '$1 == "files" {print $3}' | cut -d@ -f2)

echo; echo "--- 6. Ещё три файла подряд — все обрабатываются"
ALL_CLEAN=0
for i in 1 2 3; do
  echo "файл $i" > "$TMP/f$i.txt"
  T=$(upload "$TMP/f$i.txt" | json token); S=$(wait_checked "$T"); echo "  f$i.txt → $S"
  [ "$S" = clean ] || ALL_CLEAN=1
done
show "docker logs --since 60s worker-1 2>&1 | tail -n 3; docker logs --since 60s worker-2 2>&1 | tail -n 3"

echo
echo "  >>> Время простоя обработки: $DOWNTIME с (от docker kill до статуса clean у нового файла) <<<"

echo; echo "--- 7. Возвращаем узел $LEADER: он снова входит в кластер и догоняет очередь"
show "docker start $LEADER"
for _ in $(seq 1 60); do
  [ "$(docker inspect -f '{{.State.Health.Status}}' "$LEADER")" = healthy ] && break; sleep 2
done
sleep 3
show "queue_info $LEADER"

echo
check "лидер сменился ($LEADER → $NEW_LEADER)" "test -n '$NEW_LEADER' && test '$NEW_LEADER' != '$LEADER'"
check "файл после аварии проверен (простой $DOWNTIME с)" "test '$STATUS_AFTER' = clean"
check "следующие файлы обрабатываются" "test $ALL_CLEAN = 0"
check "узел $LEADER вернулся, у очереди снова 3 реплики" "queue_info $LEADER | grep files | grep -o 'rabbit@' | wc -l | grep -q 4"
finish
