# Технический мониторинг

Из корня проекта запускаю `python scripts/setup.py`, затем `docker compose up -d --build`. Открываю https://localhost:3443/d/docdrop под именем admin с паролем GRAFANA_PASSWORD из локального .env. Сертификат стенда самоподписанный. Для первого запуска жду готовности контейнеров и ещё два интервала сбора. Проверяю командой `python tests/metrics.py`.

Prometheus опрашивает 15 целей каждые 10 секунд с тайм-аутом 5 секунд. На панели проверяю up, затем pg_up, redis_up и nginx_up. Так различаю работающий экспортёр и доступность его источника. Для RabbitMQ использую встроенный плагин на всех трёх узлах, для HAProxy — внутренний порт 8404. Node Exporter видит Linux Docker Desktop. В Grafana Explore выбираю Prometheus.

- `sum by(instance)(rate(docdrop_requests_total[2m]))` — запросы в секунду на каждую копию без внутренних healthcheck.
- `histogram_quantile(0.95,sum by(le)(rate(docdrop_duration_seconds_bucket[2m])))` — оценка p95 обработки в API в секундах до формирования ответа.
- `sum by(reason)(increase(docdrop_denied_total[5m]))` — отказы входа, проверки адреса и роли.
- `docdrop_processed_total` и `docdrop_reconnects_total` — подтверждённые сообщения и переподключения по обработчикам.

Создаю нагрузку через `python tests/live.py` с установленным httpx. Пока нет запросов, некоторые ряды отсутствуют. Для графиков скорости жду несколько опросов. На порт приложения распространяется лимит WAF, административный интерфейс Grafana доступен отдельно только через loopback. Метрики и базу Prometheus на хост не публикую. Внутренний трафик в Docker без TLS. При изменении пароля после создания тома Grafana меняю его также в самой Grafana.
