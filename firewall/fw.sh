#!/bin/sh
# Firewall DocDrop. Работает ВНУТРИ привилегированного контейнера с --net=host,
# поэтому iptables меняет правила самой Docker-машины (Linux-хост или VM Docker Desktop).
#
# Как устроено:
#   Трафик между контейнерами идёт через цепочку FORWARD, а она первым делом
#   вызывает DOCKER-USER — место, которое Docker оставляет для правил пользователя.
#   Мы создаём свою цепочку DOCDROP и ставим переход в неё первой строкой DOCKER-USER.
#   В DOCDROP по порядку:
#     1) ответы на уже разрешённые соединения — пропустить;
#     2) явные запреты из deny.txt — в цепочку DOCDROP-DENY;
#     3) явные разрешения из rules.txt — пропустить;
#     4) всё остальное из наших подсетей или в них — в цепочку DOCDROP-DENY.
#   DOCDROP-DENY пишет пакет в журнал ядра (префикс DOCDROP-DENY) и отбрасывает его.
#   Трафик, не касающийся наших подсетей, проходит дальше без изменений.

CHAIN=DOCDROP
DENY=DOCDROP-DENY
OUR_NETS=10.1.0.0/16     # внутри лежат front-net 10.1.1.0/28 и back-net 10.1.2.0/27

# Строки «имя IP» для группы: members api → api-1 и api-2 (в обеих сетях)
members() { grep -v '^#' /fw/hosts.txt | awk -v group="$1" 'NF && ($1 == group || (group ~ /^(api|worker|pg|rabbit)$/ && index($1, group "-") == 1))'; }

add_rules() {  # add_rules ACCEPT|DENY ОТКУДА КУДА ПОРТЫ
  if [ "$1" = ACCEPT ]; then target=ACCEPT; prefix=""; else target=$DENY; prefix="deny "; fi
  members "$3" | while read -r dst_name dst_ip; do
    for port in $(echo "$4" | tr , ' '); do
      if [ "$2" = host ]; then
        iptables -A $CHAIN ! -s $OUR_NETS -d "$dst_ip" -p tcp --dport "$port" \
          -m comment --comment "${prefix}host->$dst_name:$port" -j "$target"
        continue
      fi
      members "$2" | while read -r src_name src_ip; do
        [ "$src_name" = "$dst_name" ] && continue           # сам с собой — не через firewall
        [ "${src_ip%.*}" = "${dst_ip%.*}" ] || continue     # разные сегменты: контейнеры общаются только внутри своего
        iptables -A $CHAIN -s "$src_ip" -d "$dst_ip" -p tcp --dport "$port" \
          -m comment --comment "${prefix}$src_name->$dst_name:$port" -j "$target"
      done
    done
  done
}

apply() {
  # Трафик между контейнерами одной сети (одного bridge) попадает в iptables,
  # только если включён br_netfilter. В Docker Desktop он уже включён.
  modprobe br_netfilter 2>/dev/null
  sysctl -qw net.bridge.bridge-nf-call-iptables=1 2>/dev/null \
    || echo "ВНИМАНИЕ: br_netfilter недоступен (Linux: sudo modprobe br_netfilter), правила внутри сети не сработают"

  # Цепочка запрета: записать в журнал (не чаще 30 строк в минуту) и отбросить
  iptables -N $DENY 2>/dev/null || iptables -F $DENY
  iptables -A $DENY -m limit --limit 30/min -j LOG --log-prefix "DOCDROP-DENY "
  iptables -A $DENY -j DROP

  iptables -N $CHAIN 2>/dev/null || iptables -F $CHAIN
  iptables -A $CHAIN -m conntrack --ctstate ESTABLISHED,RELATED -m comment --comment "answers" -j ACCEPT
  grep -v '^#' /fw/deny.txt | while read -r from to ports why; do
    [ -n "$from" ] && add_rules DENY "$from" "$to" "$ports"
  done
  grep -v '^#' /fw/rules.txt | while read -r from to ports why; do
    [ -n "$from" ] && add_rules ACCEPT "$from" "$to" "$ports"
  done
  iptables -A $CHAIN -s $OUR_NETS -m comment --comment "deny-all" -j $DENY
  iptables -A $CHAIN -d $OUR_NETS -m comment --comment "deny-all" -j $DENY

  [ -n "$(jump_number)" ] || iptables -I DOCKER-USER 1 -j $CHAIN
  echo "Firewall включён: $(iptables -S $CHAIN | grep -c 'j ACCEPT') разрешающих правил," \
       "$(iptables -S $CHAIN | grep -c '"deny ') явных запретов, всё остальное запрещено."
}

# Номер правила-перехода в DOCDROP внутри DOCKER-USER (пусто, если перехода нет)
jump_number() { iptables -L DOCKER-USER -n --line-numbers | awk -v chain=$CHAIN '$2 == chain { print $1; exit }'; }

reset() {
  while [ -n "$(jump_number)" ]; do
    iptables -D DOCKER-USER "$(jump_number)"
  done
  for chain in $CHAIN $DENY; do
    iptables -F $chain 2>/dev/null
  done
  for chain in $CHAIN $DENY; do
    iptables -X $chain 2>/dev/null
  done
  echo "Firewall выключен: правила DocDrop удалены, трафик идёт как в обычном Docker."
}

show() {
  echo "--- DOCKER-USER: первая строка — переход в нашу цепочку DOCDROP (остальные строки — правила Docker Desktop)"
  iptables -L DOCKER-USER -n -v --line-numbers
  echo
  echo "--- DOCDROP: все правила; pkts/bytes — сколько пакетов и байт попало под правило"
  iptables -L $CHAIN -n -v --line-numbers 2>/dev/null || echo "(цепочки нет — firewall выключен)"
  echo
  echo "--- DOCDROP-DENY: куда попадают все запреты (журнал + отбросить)"
  iptables -L $DENY -n -v 2>/dev/null
  echo
  echo "--- Последние запрещённые пакеты (журнал ядра, префикс DOCDROP-DENY)"
  denied_log
}

# Журнал запретов в коротком виде: «[время] ЗАПРЕЩЕНО api-1 → redis:6379» (последние N строк).
# Время — секунды с момента запуска Docker-машины (так его пишет ядро).
denied_log() {
  dmesg | grep 'DOCDROP-DENY.*DPT=' | tail -n "${1:-8}" \
    | sed -E 's/^\[ *([0-9.]+)\].*SRC=([^ ]+) DST=([^ ]+).*DPT=([0-9]+).*/\1 \2 \3 \4/' \
    | awk 'NR == FNR { if ($1 !~ /^#/ && NF) name[$2] = $1; next }
           { printf "[%s] ЗАПРЕЩЕНО %s → %s:%s\n", $1, ($2 in name) ? name[$2] : $2, ($3 in name) ? name[$3] : $3, $4 }' \
      /fw/hosts.txt -
}

break_rule() {  # снять разрешения ОТКУДА → КУДА, например: api redis
  # Удаляем по номеру правила, а не по тексту: iptables-nft не всегда находит правило с комментарием по тексту.
  # Идём с конца, чтобы номера оставшихся правил не сдвигались.
  # В выводе «iptables -S» первая строка — «-N DOCDROP», поэтому номер правила = номер строки − 1.
  matches=$(iptables -S $CHAIN | grep -nE "comment \"?$1[^ ]*->$2" | sort -rn)
  echo "$matches" | while IFS=: read -r line rule; do
    [ -n "$line" ] || continue
    iptables -D $CHAIN $((line - 1)) && echo "Снято правило: ${rule#-A $CHAIN }"
  done
  # Уже открытые соединения этой пары тоже рвём, иначе они продолжат работать
  members "$1" | while read -r _ src; do
    members "$2" | while read -r _ dst; do conntrack -D -s "$src" -d "$dst" >/dev/null 2>&1; done
  done
}

case "$1" in
  apply) apply ;;
  reset) reset ;;
  show)  show ;;
  break) break_rule "$2" "$3" ;;
  log)   denied_log 100 ;;
  *)     echo "использование: apply | reset | show | log | break ОТКУДА КУДА"; exit 1 ;;
esac
