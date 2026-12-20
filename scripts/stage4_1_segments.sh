#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
header "Сегменты сети" "Сверяю состав сетей запущенного проекта с Compose"
python3 tests/networks.py || FAILED=1
finish
