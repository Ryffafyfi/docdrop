# DocDrop — сервис передачи документов

Репозиторий: <https://github.com/Ryffafyfi/docdrop>

Пользователь загружает документ и получает ссылку. По ссылке файл может скачать кто угодно —
но только после автоматической проверки (белый список расширений, размер, SHA-256).
Для управления документами вхожу в аккаунт. [Пользователи, роли и доступ по IP](docs/ACCESS.md).

**Команда:** Рафаэль Фаттахов — приложение, Саид Мирзоев — инфраструктура.

## Запуск

Нужны Python 3, OpenSSL, Docker и Docker Compose (Docker Desktop на Mac/Windows или Docker Engine на Linux).

```bash
python3 scripts/setup.py
docker compose up -d --build --wait
```

Для сбора журналов оставляю во втором терминале `python scripts/logs.py`.

На выделенном Linux-стенде применяю правила командой `bash firewall/apply.sh`. Она изменяет iptables хоста Docker.

После запуска открываю <https://localhost:8443>. [Замена и отзыв сертификата](docs/TLS.md).
Если порты заняты, настраиваю `GRAFANA_PORT` и `HTTPS_PORT` в `.env`.


Остановить: `docker compose down` (данные сохранятся), `docker compose down -v` (с удалением данных).

## Как показать каждый пункт требований

Каждый скрипт печатает команды и их вывод, а в конце — PASS или FAIL. Разрушающие (этап 5) сами возвращают стенд в исходное состояние.

| Пункт | Команда |
| --- | --- |
| 2.1 hello-world | `scripts/stage2_1_hello.sh` |
| 2.2 отдельные сервисы | `scripts/stage2_2_services.sh` |
| 2.3 docker-compose | `docker compose up -d --build --wait && docker compose ps` |
| 2.4 БД, кеш, брокер | `scripts/stage2_4_infra.sh` |
| 3.1 INSERT/SELECT/UPDATE/DELETE | `scripts/stage3_1_crud.sh` |
| 3.2 SQL-схема | `scripts/stage3_2_schema.sh` |
| 3.3 кеш Redis | `scripts/stage3_3_cache.sh` |
| 3.4 брокер RabbitMQ | `scripts/stage3_4_broker.sh` |
| сессии | `scripts/stage3_sessions.sh` |
| 4.1 сегменты сети | `scripts/stage4_1_segments.sh` |
| 4.2 firewall управляет связью | `scripts/stage4_2_firewall.sh` |
| 4.3 все правила | `firewall/show.sh` |
| 4.4 разрешённое проходит, запрещённое нет | `scripts/stage4_4_allowed_denied.sh` |
| 4.5 снятие правила ломает, возврат чинит | `scripts/stage4_5_break_rule.sh` (вручную: `firewall/break.sh api redis`, `firewall/fix.sh`) |
| 5.1 failover PostgreSQL | `scripts/failover_pg.sh` |
| 5.2 failover RabbitMQ | `scripts/failover_rabbit.sh` |
| отказ api и worker | `scripts/failover_app.sh` |
| 5.3 бэкап и восстановление | `scripts/stage5_3_backup_restore.sh` (вручную: `backup/backup.sh`, `backup/restore.sh`) |
| отказ Redis (известный риск) | `scripts/failover_redis.sh` |

Если стенд сломался: `scripts/pg_reset.sh`, `docker compose up -d --wait`, `firewall/apply.sh`.

## Что внутри

```
браузер → frontend (nginx :443) → HAProxy → api-1 / api-2 ─┬─ Postgres: pg-primary → pg-standby (репликация)
                                                          ├─ Redis (сессии, кеш, AOF)
                                                          └─ RabbitMQ: rabbit-1/2/3 (quorum-очередь files)
                                                                   └→ worker-1 / worker-2 (проверка файлов)
```

Сети: `front-net` 10.1.1.0/28 (frontend, haproxy, api) и `back-net` 10.1.2.0/28 (всё с данными, без выхода наружу).
Firewall (iptables) пропускает только соединения из матрицы `firewall/rules.txt`.

[Метрики, Grafana и проверка источников](docs/MONITORING.md)

[Журналы и уведомления](docs/EVENTS.md)

## Структура репозитория

| Путь | Что это | Чья зона |
| --- | --- | --- |
| `frontend/` | `index.html` (страница на чистом JS) и `nginx.conf` | A |
| `api/app.py` | API на FastAPI: загрузка, список, кеш, сессии, скачивание | A |
| `worker/worker.py` | фоновая проверка файлов из очереди | A |
| `db/init.sql` | схема БД: таблицы `files` и `events` | A |
| `docker-compose.yml` | 22 контейнера, сети, тома | B |
| `frontend/`, `tests/waf.py` | [WAF и ограничение частоты запросов](docs/WAF.md) | A, B |
| `haproxy/`, `k8s/` | [Балансировка запросов и проверка нагрузки](docs/BALANCING.md) | B |
| `postgres/` | роль узла (primary/standby) и пользователь репликации | B |
| `rabbitmq/` | конфиг кластера и erlang cookie | B |
| `firewall/` | правила (`rules.txt`, `hosts.txt`) и скрипты `apply/show/break/fix/reset/probe` | B |
| `backup/` | `backup.sh` и `restore.sh` | B |
| `scripts/` | демонстрация пунктов требований: `stage2_*`, `stage3_*` (A), `stage4_*`, `stage5_*`, `failover_*` (B) | A / B |
| `docs/` | документация (ниже) | A / B |
| `presentation/` | `predzashchita.pptx` — презентация к предзащите | общая |

## Граница ответственности

- **Студент A, Рафаэль Фаттахов — «Приложение»:** `frontend/`, `api/`, `worker/`, `db/init.sql`,
  `docs/JUSTIFICATION.md`, `docs/ARCHITECTURE.md`, скрипты `stage2_*` и `stage3_*`.
- **Студент B, Саид Мирзоев — «Инфраструктура»:** `docker-compose.yml`, `postgres/`, `rabbitmq/`, `firewall/`,
  `backup/`, `docs/NETWORK.md`, `docs/SLO.md`, скрипты `stage4_*`, `stage5_*`, `failover_*`, `pg_reset.sh`.
- **Контракт между ними** — переменные из `.env.example`:

  | Переменная | Что это |
  | --- | --- |
  | `DATABASE_URL` | строка подключения к Postgres с двумя хостами и `target_session_attrs=read-write` |
  | `REDIS_URL` | адрес Redis с паролем |
  | `RABBITMQ_HOSTS`, `RABBITMQ_USER`, `RABBITMQ_PASSWORD` | список узлов кластера и учётная запись |

  Приложение знает про инфраструктуру только это. B может перенести Postgres на другой хост или добавить
  узел RabbitMQ, не трогая код A; A может менять код, не трогая compose (кроме нового сервиса).

**Баланс объёма.** Часть B получилась тяжелее (репликация, кластер, firewall, бэкапы), поэтому
`docs/ARCHITECTURE.md` (общая схема и потоки) и общая библиотека скриптов `scripts/lib.sh` перенесены в зону A.

## Документы

| Документ | О чём |
| --- | --- |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | схема контейнеров и сетей, роли, три потока: загрузка → проверка → скачивание |
| [docs/JUSTIFICATION.md](docs/JUSTIFICATION.md) | целесообразность микросервисов по таблице семинара 2 |
| [docs/NETWORK.md](docs/NETWORK.md) | сегменты, IP-план, матрица firewall, как проверить |
| [docs/SLO.md](docs/SLO.md) | SLI, SLO, MTBF, MTTR (измеренные), RPO, RTO, бэкапы, риски |
