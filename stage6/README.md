# Семинар 6. Балансировка нагрузки

В DocDrop уже были две копии API. Теперь nginx отдаёт страницу и передаёт запросы приложения в HAProxy на порт 8080. HAProxy по очереди выбирает api-1 и api-2. Каждые две секунды он запрашивает /api/health. После двух ошибок копия исключается из балансировки, после двух успешных проверок возвращается. Порт балансировщика в Compose доступен только внутри front-net. Для каждой копии API выделен предел 0,75 CPU и 384 МиБ памяти.

В матрице firewall прямое разрешение frontend → api заменено двумя разрешениями. Теперь frontend обращается к haproxy на 8080, а haproxy к api на 8000. Схемы в docs, подготовленные к предзащите, описывают предыдущую версию.

## Проверка на двух подах Kubernetes

Нужны Docker с Linux-контейнерами, kind, kubectl и Python 3. Выполнять из корня проекта в Bash или WSL. Используйте отдельный кластер с новым именем. Команды импорта проверены на linux/amd64.

```bash
export KUBECONFIG="$(mktemp -d)/config"
kind create cluster --name docdrop-s6 --kubeconfig "$KUBECONFIG" --image kindest/node:v1.35.0
docker build -t docdrop-stage6-api:local api
docker pull haproxy:3.0-alpine
docker save --platform linux/amd64 docdrop-stage6-api:local haproxy:3.0-alpine | docker exec -i docdrop-s6-control-plane ctr -n k8s.io images import --platform linux/amd64 -
kubectl create namespace docdrop-s6
kubectl -n docdrop-s6 apply -f stage6/pods.yml
kubectl -n docdrop-s6 rollout status deployment/api
kubectl -n docdrop-s6 rollout status deployment/balance
kubectl -n docdrop-s6 get pods
kubectl -n docdrop-s6 port-forward deployment/balance 9086:8080
```

Во втором терминале в корне проекта выполните `python3 stage6/load.py`. После проверки остановите port-forward через Ctrl+C. Одноразовый кластер можно убрать в первом терминале командой `kind delete cluster --name docdrop-s6 --kubeconfig "$KUBECONFIG"`.

Сервис api без ClusterIP возвращает через DNS адреса готовых подов. HAProxy получает оба адреса, проверяет их состояние и распределяет запросы сам. Для упражнения открыт только GET /api/hello. Он возвращает имя пода и не использует БД, Redis или RabbitMQ. Для каждого пода указаны запросы и пределы CPU и памяти.

## Проверка через Compose

На отдельной машине с запущенным Compose этого этапа выполните `python3 stage6/load.py --port 80`, заменив 80 на HTTP_PORT из .env при необходимости. Не запускайте две версии DocDrop одновременно с одинаковыми именами контейнеров и сетей.

## Фактический результат

Скрипт делает 40 локальных запросов в четыре потока. Он проверяет код HTTP и сообщение API, подсчитывает ответы по имени копии и завершается с ошибкой, если ответила только одна копия. p95 — время, за которое завершились как минимум 95% запросов.

| Среда | HTTP 200 | Первая копия | Вторая копия | p95 | Максимум |
|---|---:|---:|---:|---:|---:|
| Kubernetes через port-forward | 40/40 | 20 | 20 | 113,2 мс | 115,2 мс |
| Compose через nginx и HAProxy | 40/40 | 20 | 20 | 297,2 мс | 301,0 мс |

В Kubernetes ответили api-5c8486576d-6hhk5 и api-5c8486576d-mf22v. В Compose ответили api-1 и api-2. Для прогона Compose использовались четыре контейнера в отдельной сети и временный локальный порт 19086. Полная конфигурация проверена через docker compose config. Правила хоста не менялись. Этот тест показывает распределение запросов, предельную пропускную способность он не измеряет.
