# DocDrop — сервис передачи документов

[Семинар 6. HAProxy, два пода и результаты нагрузочного теста](stage6/README.md)

Ниже приведено описание предзащиты. С этапа 6 балансировку между копиями API выполняет HAProxy.

Репозиторий: <https://github.com/Ryffafyfi/docdrop>

Пользователь загружает документ и получает ссылку. По ссылке файл может скачать кто угодно —
но только после автоматической проверки (белый список расширений, размер, SHA-256).
Логина нет: файлы привязаны к анонимной сессии (cookie `sid`)

**Команда:** Рафаэль Фаттахов — приложение (этапы 1–3), Саид Мирзоев — инфраструктура (этапы 4–5).

## Запуск в 3 команды

Нужны Docker и Docker Compose (Docker Desktop на Mac/Windows или Docker Engine на Linux).

```bash
cp .env.example .env
docker compose up -d --build --wait
firewall/apply.sh
```

Откройте <http://localhost>. Первый запуск — около минуты (плюс скачивание образов, если их ещё нет);
на чистом клоне замерено 24 с до состояния «все 11 контейнеров healthy».
Если порт 80 занят, поменяйте `HTTP_PORT` в `.env`.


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
браузер → frontend (nginx :80) → api-1 / api-2 ─┬─ Postgres: pg-primary → pg-standby (репликация)
                                                ├─ Redis (сессии, кеш, AOF)
                                                └─ RabbitMQ: rabbit-1/2/3 (quorum-очередь files)
                                                         └→ worker-1 / worker-2 (проверка файлов)
```

Сети: `front-net` 10.1.1.0/28 (frontend, api) и `back-net` 10.1.2.0/28 (всё с данными, без выхода наружу).
Firewall (iptables) пропускает только соединения из матрицы `firewall/rules.txt`.

## Структура репозитория

| Путь | Что это | Чья зона |
| --- | --- | --- |
| `frontend/` | `index.html` (страница на чистом JS) и `nginx.conf` | A |
| `api/app.py` | API на FastAPI: загрузка, список, кеш, сессии, скачивание | A |
| `worker/worker.py` | фоновая проверка файлов из очереди | A |
| `db/init.sql` | схема БД: таблицы `files` и `events` | A |
| `docker-compose.yml` | все 11 контейнеров, сети, тома | B |
| `postgres/` | роль узла (primary/standby) и пользователь репликации | B |
| `rabbitmq/` | конфиг кластера и erlang cookie | B |
| `firewall/` | правила (`rules.txt`, `hosts.txt`) и скрипты `apply/show/break/fix/reset/probe` | B |
| `backup/` | `backup.sh` и `restore.sh` | B |
| `scripts/` | демонстрация пунктов требований: `stage2_*`, `stage3_*` (A), `stage4_*`, `stage5_*`, `failover_*` (B) | A / B |
| `docs/` | документация (ниже) | A / B |
| `presentation/` | `predzashchita.pptx` — презентация к предзащите | общая |

## Граница ответственности

- **Студент A, Рафаэль Фаттахов — «Приложение» (этапы 1–3):** `frontend/`, `api/`, `worker/`, `db/init.sql`,
  `docs/JUSTIFICATION.md`, `docs/ARCHITECTURE.md`, скрипты `stage2_*` и `stage3_*`.
- **Студент B, Саид Мирзоев — «Инфраструктура» (этапы 4–5):** `docker-compose.yml`, `postgres/`, `rabbitmq/`, `firewall/`,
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
