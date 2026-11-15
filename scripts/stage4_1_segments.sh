#!/usr/bin/env bash
# Этап 4, пункт 1: описаны сегменты используемых сетей.
source "$(dirname "$0")/lib.sh"
header "Этап 4.1 — сегменты сети" "front-net 10.1.1.0/28 (nginx + api) и back-net 10.1.2.0/28 (данные, internal); описание — docs/NETWORK.md"

for net in docdrop-front-net docdrop-back-net; do
  show "docker network inspect $net -f '{{.Name}}: подсеть {{(index .IPAM.Config 0).Subnet}}, internal={{.Internal}}'"
  show "docker network inspect $net -f '{{range .Containers}}{{.Name}} {{.IPv4Address}}{{println}}{{end}}' | sort"
done
show "grep -A12 'Сегменты' docs/NETWORK.md | head -14"

FRONT=$(docker network inspect docdrop-front-net -f '{{range .Containers}}{{.Name}} {{end}}')
BACK=$(docker network inspect docdrop-back-net -f '{{range .Containers}}{{.Name}} {{end}}')
echo
check "front-net = 10.1.1.0/28" "docker network inspect docdrop-front-net -f '{{(index .IPAM.Config 0).Subnet}}' | grep -qx 10.1.1.0/28"
check "back-net = 10.1.2.0/28 и internal (нет выхода наружу)" "docker network inspect docdrop-back-net -f '{{(index .IPAM.Config 0).Subnet}} {{.Internal}}' | grep -qx '10.1.2.0/28 true'"
check "в front-net только frontend, api-1, api-2" "test \$(echo $FRONT | wc -w) -eq 3 && echo '$FRONT' | grep -q frontend"
check "frontend не подключён к back-net" "! echo '$BACK' | grep -q frontend"
check "БД, кеш и брокер не подключены к front-net" "! echo '$FRONT' | grep -qE 'pg-|redis|rabbit|worker'"
check "frontend не видит redis (другой сегмент)" "! firewall/probe.sh frontend redis 6379"
finish
