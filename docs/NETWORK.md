# Сеть и firewall

Настройки — `docker-compose.yml` (раздел `networks`), `firewall/`.

## Сегменты

Подсеть данных расширил до /27 для экспортёров. В отдельной внутренней сети obs соединяю Grafana, Prometheus, Node Exporter и компоненты ELK. Адреса и разрешения мониторинга перечислены в firewall/hosts.txt и firewall/rules.txt.

| Сегмент | Подсеть | Выход наружу | Кто внутри | Зачем |
| --- | --- | --- | --- | --- |
| `front-net` | 10.1.1.0/28 | да (443 и 3443 frontend на loopback) | frontend, haproxy, api-1, api-2, prometheus, grafana, nginx-exporter | «витрина»: сюда приходит пользователь |
| `back-net` | 10.1.2.0/27 | **нет** (`internal: true`) | api-1, api-2, worker-1, worker-2, pg-primary, pg-standby, redis, rabbit-1..3, prometheus, экспортёры PostgreSQL и Redis | данные и фоновая обработка |
| `obs` | назначается Docker | **нет** (`internal: true`) | prometheus, node, grafana, elasticsearch, logstash, kibana | метрики и события |

**frontend вообще не подключён к сети с данными**. Даже если nginx взломают,
напрямую до Postgres и Redis ему не достучаться: пакет может уйти только через шлюз Docker-машины,
а там его отбрасывает firewall (и изоляция internal-сети Docker). В обеих сетях работают API и Prometheus. Доступ Prometheus к приложениям нужен для внутреннего опроса метрик.

### IP-план

Адреса статические (заданы в `docker-compose.yml`), чтобы правила firewall читались по адресам.
`.1` в каждой подсети — шлюз Docker.

| Контейнер | front-net | back-net |
| --- | --- | --- |
| frontend | 10.1.1.2 | — |
| haproxy | 10.1.1.5 | — |
| api-1 | 10.1.1.3 | 10.1.2.2 |
| api-2 | 10.1.1.4 | 10.1.2.3 |
| worker-1 | — | 10.1.2.4 |
| worker-2 | — | 10.1.2.5 |
| pg-primary | — | 10.1.2.6 |
| pg-standby | — | 10.1.2.7 |
| redis | — | 10.1.2.8 |
| rabbit-1 / rabbit-2 / rabbit-3 | — | 10.1.2.9 / .10 / .11 |
| prometheus | 10.1.1.6 | 10.1.2.12 |
| nginx-exporter | 10.1.1.7 | — |
| grafana | 10.1.1.8 | — |
| redis-exporter | — | 10.1.2.13 |
| primary-exporter / standby-exporter | — | 10.1.2.14 / .15 |

## Как устроен firewall

- Это **iptables** на Docker-машине (на Linux — сам хост, на Mac/Windows — виртуалка Docker Desktop).
- Трафик между контейнерами проходит через цепочку `FORWARD`, а она первым делом вызывает
  `DOCKER-USER` — место, которое Docker оставляет для правил пользователя.
- Мы создаём свою цепочку **`DOCDROP`** и ставим переход в неё первой строкой `DOCKER-USER`.
  Сам `DOCKER-USER` не очищаем: в Docker Desktop там лежат его собственные правила.
- Правила применяет привилегированный вспомогательный контейнер
  (`docker run --rm --privileged --net=host docdrop-fw ...`), поэтому **sudo на ноутбуке не нужен**.
- Порядок правил в `DOCDROP`:
  1. ответы на уже разрешённые соединения (`ESTABLISHED,RELATED`) — пропустить;
  2. явные запреты из `firewall/deny.txt` — в цепочку `DOCDROP-DENY`;
  3. явные разрешения из `firewall/rules.txt` — пропустить;
  4. всё остальное из наших подсетей или в них — тоже в `DOCDROP-DENY`.
- Цепочка `DOCDROP-DENY` **записывает пакет в журнал** (`LOG`, префикс `DOCDROP-DENY`) и **отбрасывает** (`DROP`).
- Политика: **запрещено всё, что явно не разрешено**.

## Матрица разрешений

Источник правды — `firewall/rules.txt`. Группа раскрывается по префиксу имени
(`api` = api-1 и api-2), а адреса берутся из `firewall/hosts.txt`. Правила создаются только для пар внутри
одного сегмента. Дополнительные разрешения для мониторинга приведены в конце rules.txt.

| Откуда | Куда | Протокол / порт | Зачем |
| --- | --- | --- | --- |
| host (ноутбук) | frontend | TCP 443 и 3443 | приложение и Grafana |
| frontend | haproxy | TCP 8080 | запросы к API и короткие ссылки |
| haproxy | api-1, api-2 | TCP 8000 | балансировка и проверка доступности |
| api-1, api-2 | pg-primary, pg-standby | TCP 5432 | SQL; клиент сам выбирает primary |
| api-1, api-2 | redis | TCP 6379 | сессии и кеш |
| api-1, api-2 | rabbit-1..3 | TCP 5672 | публикация событий |
| worker-1, worker-2 | pg-primary, pg-standby | TCP 5432 | статусы и журнал событий |
| worker-1, worker-2 | redis | TCP 6379 | инвалидация кеша |
| worker-1, worker-2 | rabbit-1..3 | TCP 5672 | чтение очереди |
| pg-standby ↔ pg-primary | | TCP 5432 | репликация (в обе стороны — чтобы после failover вернуть схему) |
| rabbit-N ↔ rabbit-M | | TCP 4369, 25672, 35672–35682 | кластер: epmd, межузловой порт, CLI-утилиты |
| ответы на разрешённые соединения | | любой | `ESTABLISHED,RELATED` |
| frontend | grafana | TCP 3000 | доступ к панели через nginx |
| prometheus | api, worker, haproxy, rabbit | TCP 8000, 9101, 8404, 15692 соответственно | метрики сервисов |
| prometheus | nginx-exporter, redis-exporter, экспортёры PostgreSQL | TCP 9113, 9121, 9187 соответственно | метрики экспортёров |
| nginx-exporter | frontend | TCP 8082 | stub_status |
| redis-exporter | redis | TCP 6379 | состояние кеша |
| primary-exporter, standby-exporter | соответствующий узел PostgreSQL | TCP 5432 | состояние БД |
| **всё остальное** | | | **LOG + DROP** |

### Явные запреты (`firewall/deny.txt`, 18 правил)

Они сработали бы и так (запрет всего остального), но отдельная строка со счётчиком делает запрет наглядным.

| Откуда | Куда | Порт | Почему |
| --- | --- | --- | --- |
| worker-1, worker-2 | api-1, api-2 | 8000 | worker работает только через брокер |
| api-1, api-2 | rabbit-1..3 | 15672 | панель управления RabbitMQ закрыта для приложения |
| worker-1, worker-2 | rabbit-1..3 | 15672 | то же для worker'а |
| redis | pg-primary, pg-standby | 5432 | хранилища не общаются между собой |

Цепочка отбрасывает остальной пересылаемый трафик с адресами из `10.1.0.0/16`. Отдельная сеть `obs` изолирована настройками Docker. Правила из этой цепочки сами по себе не контролируют весь трафик внутри `obs`.

## Как проверить

```bash
firewall/apply.sh                         # включить
firewall/show.sh                          # все правила со счётчиками + последние запреты
firewall/probe.sh worker-1 api-1 8000     # → НЕ ПРОХОДИТ
firewall/probe.sh api-1 redis 6379        # → ПРОХОДИТ
firewall/break.sh api redis               # снять легитимное правило → сайт отвечает 503
firewall/fix.sh                           # вернуть
firewall/reset.sh                         # выключить firewall целиком
```

Готовые сценарии с PASS/FAIL: `scripts/stage4_1_segments.sh` … `scripts/stage4_5_break_rule.sh`.

## Что важно знать

- Firewall не входит в `docker compose`: это правила самой Docker-машины, их применяет `firewall/apply.sh`.
  Правила живут в памяти; после перезапуска Docker Desktop (или хоста) выполните `firewall/apply.sh` ещё раз.
- `firewall/show.sh` показывает и чужие строки в `DOCKER-USER` — это правила самого Docker Desktop (прокси и т. п.), мы их не трогаем.
- `firewall/break.sh` не только удаляет правило, но и рвёт уже открытые соединения этой пары (`conntrack -D`): иначе пул соединений api к Redis продолжал бы работать по старому разрешению `ESTABLISHED`.
- Внутри одной bridge-сети пакеты проходят через iptables, только если включён `br_netfilter` (`net.bridge.bridge-nf-call-iptables=1`). В Docker Desktop он включён; `apply.sh` на всякий случай включает его сам.
