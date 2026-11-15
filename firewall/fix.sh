#!/usr/bin/env bash
# Вернуть снятые правила: заново применяем всю матрицу.
exec "$(dirname "$0")/apply.sh"
