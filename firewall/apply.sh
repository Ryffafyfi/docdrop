#!/usr/bin/env bash
# Включить firewall: матрица разрешений из firewall/rules.txt, остальное запрещено.
cd "$(dirname "$0")" && docker build -q -t docdrop-fw . >/dev/null || exit 1
docker run --rm --privileged --net=host docdrop-fw apply
