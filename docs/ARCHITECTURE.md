# Архитектура DocDrop

[Отдельное описание мониторинга](MONITORING.md)

## Схема приложения

```mermaid
flowchart LR
    user([Браузер<br/>ноутбук])

    subgraph front["front-net 10.1.1.0/28"]
        fe["frontend<br/>nginx + WAF :443<br/>10.1.1.2"]
        lb["HAProxy :8080<br/>10.1.1.5"]
        a1f["api-1<br/>10.1.1.3"]
        a2f["api-2<br/>10.1.1.4"]
    end

    subgraph back["back-net 10.1.2.0/27 (internal, без выхода наружу)"]
        a1b["api-1<br/>10.1.2.2"]
        a2b["api-2<br/>10.1.2.3"]
        w1["worker-1<br/>10.1.2.4"]
        w2["worker-2<br/>10.1.2.5"]
        pgp[("pg-primary<br/>10.1.2.6")]
        pgs[("pg-standby<br/>10.1.2.7")]
        rd[("redis<br/>10.1.2.8")]
        rb["RabbitMQ<br/>rabbit-1/2/3<br/>10.1.2.9–11"]
    end

    user -- "HTTPS :8443 → :443" --> fe
    fe -- ":8080" --> lb
    lb -- ":8000" --> a1f & a2f
    a1f -.- a1b
    a2f -.- a2b
    a1b & a2b -- "SQL" --> pgp
    a1b & a2b -- "сессии, кеш" --> rd
    a1b & a2b -- "события" --> rb
    rb -- "очередь files" --> w1 & w2
    w1 & w2 -- "статус, счётчик" --> pgp
    w1 & w2 -- "инвалидация" --> rd
    pgp -- "потоковая репликация" --> pgs
```

Пунктир соединяет два интерфейса одного контейнера API. В обе сети также входит Prometheus. Контейнер frontend подключён только к front-net.

## Метрики и журналы

```mermaid
flowchart LR
    admin[Оператор] -->|HTTPS 3443| web[nginx]
    web -->|3000| graph[Grafana]
    graph -->|PromQL| prom[Prometheus]
    prom -->|опрос| targets[API, worker, HAProxy, RabbitMQ]
    prom -->|опрос| exporters[Linux, nginx, Redis, PostgreSQL]
    logs[Журналы Docker] --> collector[scripts/logs.py]
    collector -->|NDJSON| ls[Logstash]
    ls -->|индексация| es[(Elasticsearch)]
    ls -->|warning / alert| console[Консоль]
    graph -->|поиск| es
    kib[Kibana] --> es
```

Компоненты ELK доступны внутри `obs`. Сборщик запускаю на хосте. Состав всех трёх сетей приведён в [сетевом плане](NETWORK.md).

## Компоненты

| Компонент | Что делает | Технология | Копий | Чья зона |
| --- | --- | --- | --- | --- |
| haproxy | распределяет запросы между api-1 и api-2 | HAProxy 3.0 | 1 | B |
| frontend | отдаёт страницу `index.html`, проксирует `/api/` и короткие ссылки `/<token>` на HAProxy, также принимает HTTPS для Grafana на отдельном порту | nginx + ModSecurity + OWASP CRS | 1 | A |
| api | REST API: загрузка, список, метаданные, переименование, продление, удаление, скачивание по короткой ссылке; сессии | Python 3.12, FastAPI | 2 | A |
| worker | фоновая проверка файлов, счётчик скачиваний, журнал событий | Python 3.12, pika | 2 | A |
| pg-primary / pg-standby | источник истины: таблицы `files` и `events`; standby — горячая копия | PostgreSQL 17, потоковая репликация | 2 | B |
| redis | сессии `session:{id}` (TTL 24 ч) и кеш метаданных `file:{token}` (TTL 60 с); AOF | Redis 7.4 | 1 | B |
| rabbit-1/2/3 | брокер событий; quorum-очередь `files` реплицирована на 3 узла | RabbitMQ 4.1 | 3 | B |
| firewall | iptables-цепочка `DOCDROP`: разрешено только то, что в матрице | iptables (вспомогательный контейнер) | — | B |

Файлы хранятся прямо в Postgres (`bytea`) — намеренно: так репликация и бэкап покрывают и документы.
В продакшене файлы лежали бы в S3, а в БД — только ссылка на объект.

## Поток 1. Загрузка

```mermaid
sequenceDiagram
    participant B as Браузер
    participant N as nginx
    participant H as HAProxy
    participant A as api-1/api-2
    participant R as Redis
    participant P as Postgres
    participant Q as RabbitMQ
    B->>N: POST /api/files (multipart, ≤ 5 МБ)
    N->>H: POST /api/files
    H->>A: выбирает доступную копию
    A->>R: сессия: EXPIRE session:{sid} (или создать новую, Set-Cookie sid)
    A->>P: INSERT INTO files (... status='pending')
    A->>Q: событие file_uploaded {token} (ждём подтверждения брокера)
    A-->>B: 201 {token, link: /<token>, status: pending}  (token — 24 буквы и цифры, ссылка действует 1 час)
    Note over A,Q: если брокер недоступен — строка удаляется (компенсация), ответ 503
```

## Поток 2. Проверка (фоном)

```mermaid
sequenceDiagram
    participant Q as RabbitMQ (очередь files)
    participant W as worker-1/worker-2
    participant P as Postgres
    participant R as Redis
    participant A as API
    participant B as Браузер
    Q->>W: file_uploaded {token}
    W->>P: SELECT filename, size, content
    Note over W: расширение в белом списке (pdf, docx, txt, png, jpg)?<br/>0 < размер ≤ 5 МБ? SHA-256
    W->>P: UPDATE files SET status = clean / rejected, sha256<br/>INSERT INTO events
    W->>R: DEL file:{token} (кеш устарел)
    W->>Q: ack (только после коммита в БД)
    B->>A: GET /api/files через nginx и HAProxy
    A->>P: SELECT списка по session_id
    A-->>B: список со статусом проверки
```

## Поток 3. Скачивание

```mermaid
sequenceDiagram
    participant X as Любой человек со ссылкой
    participant A as api
    participant P as Postgres
    participant Q as RabbitMQ
    participant W as worker
    X->>A: GET /{token} (без сессии; nginx принимает ссылки из 8 или 24 символов)
    A->>P: SELECT status, expires_at, content
    alt status = clean и срок не истёк
        A->>Q: file_downloaded {token}
        A-->>X: 200, файл (Content-Disposition: attachment)
        Q->>W: file_downloaded
        W->>P: UPDATE downloads = downloads + 1
    else pending / rejected / истёк / нет
        A-->>X: 409 / 403 / 410 / 404
    end
```

## Ключевые решения в одну строку

- **Сессии аккаунта**: случайный `sid` (32 байта) в cookie `Secure; HttpOnly; SameSite=Lax`, запись в Redis. Чужой файл → 404, а не 403.
- **Cache-aside** для метаданных: чтение — Redis → Postgres → запись в Redis на 60 с; любая запись — `DEL` ключа.
- **Асинхронная проверка через брокер**: загрузка не ждёт проверки; если worker упал — сообщение не потеряется (ack после коммита).
- **Две копии api и worker**: HAProxy и брокер сами распределяют работу; до исключения неисправной копии возможны ошибки и задержки.
- **Postgres primary + standby**: после ручного повышения реплики клиенты при новом соединении выбирают доступный узел для записи (`target_session_attrs=read-write`).
- **RabbitMQ из трёх узлов + quorum-очередь**: очередь живёт, пока работает большинство (2 из 3).
