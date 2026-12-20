# Балансировка запросов

nginx отдаёт статические файлы и передаёт запросы к API на `haproxy:8080`.
HAProxy по очереди направляет их на `api-1:8000` и `api-2:8000`.
Проверка `GET /api/health` выполняется каждые 2 секунды. После двух ошибок
HAProxy исключает копию из пула, после двух успешных проверок возвращает её.

## Docker Compose

Конфигурация находится в `haproxy/haproxy.cfg`. Для каждой копии API установлены
лимиты 0,75 CPU и 384 МиБ памяти. Для проверки запущенного сервиса выполните
`python3 scripts/load.py --port 8443`. Если поменяли HTTPS_PORT, укажите его значение.

## Kubernetes

Манифест `k8s/balance.yml` поднимает два пода API и HAProxy.
Сервис без ClusterIP возвращает адреса подов через DNS. Доступен только
`GET /api/hello`, которому не нужны хранилища.

Сначала выполняю `python3 scripts/cert.py`, если сертификат ещё не создан. Для запуска нужны Bash, Docker (linux/amd64), kind и kubectl.

```bash
export KUBECONFIG="$(mktemp -d)/config"
kind create cluster --name docdrop-lb --kubeconfig "$KUBECONFIG" --image kindest/node:v1.35.0
docker build -t docdrop-api:local api
docker pull haproxy:3.0-alpine
docker save --platform linux/amd64 docdrop-api:local haproxy:3.0-alpine | docker exec -i docdrop-lb-control-plane ctr -n k8s.io images import --platform linux/amd64 -
kubectl create namespace docdrop-lb
kubectl -n docdrop-lb create secret generic docdrop-tls --from-file=site.pem=private/tls/site.pem
kubectl -n docdrop-lb apply -f k8s/balance.yml
kubectl -n docdrop-lb rollout status deployment/api
kubectl -n docdrop-lb rollout status deployment/balance
kubectl -n docdrop-lb get pods
kubectl -n docdrop-lb port-forward deployment/balance 9086:8443
```

Во втором терминале выполните `python3 scripts/load.py`. По умолчанию используется порт 9086.

## Нагрузочный тест

На порту 9086 отправляю 40 запросов, на остальных портах — 10 с учётом [лимита WAF](WAF.md). Перед запуском в Compose выдерживаю минуту без запросов с этого IP. Скрипт отправляет запросы в четыре потока и группирует ответы по полю
`instance`. Для сравнения сохраняю результаты исходного HTTP-запуска без обращения к БД.

| Стенд | HTTP 200 | Первая копия | Вторая копия | p95 |
|---|---:|---:|---:|---:|
| Compose с WAF, HTTPS | 10/10 | 5 | 5 | 45,1 мс |
| Compose до включения лимита | 40/40 | 20 | 20 | 297,2 мс |
| Kubernetes, port-forward | 40/40 | 20 | 20 | 113,2 мс |
