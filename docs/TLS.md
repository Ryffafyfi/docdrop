# HTTPS

Для локального запуска создаю сертификат командой `python3 scripts/cert.py` из корня проекта. Сертификат действует 30 дней для localhost и 127.0.0.1. Закрытый ключ храню в private/tls/site.pem и не добавляю в Git. В Windows подходит OpenSSL из Git for Windows.

В Compose открываю 127.0.0.1:8443 для приложения и 127.0.0.1:3443 для Grafana. nginx принимает TLS 1.2 и 1.3 на порту 443. Внутренние соединения Docker остаются HTTP. Для проверки готовности nginx использую отдельный порт 8081, доступный только внутри контейнера через loopback. В Kubernetes TLS принимает HAProxy.

Проверяю сертификат и доступность API.

```bash
openssl x509 -in private/tls/site.crt -noout -dates -fingerprint -sha256
curl --cacert private/tls/site.crt https://localhost:8443/api/health
```

## Замена и отзыв

1. При утечке ключа останавливаю входящий трафик. Для самоподписанного сертификата убираю старую копию из доверенных на клиентах. Если сертификат выдал УЦ, запрашиваю отзыв по серийному номеру и проверяю статус через CRL или OCSP.
2. Выпускаю новую пару командой `python3 scripts/cert.py`. Для сертификата от УЦ заменяю site.crt и site.pem соответствующей цепочкой и новым ключом.
3. Проверяю конфигурацию командой `docker compose run --rm --no-deps frontend nginx -t`, затем выполняю `docker compose up -d --force-recreate frontend`. При замене в Kubernetes обновляю Secret и перезапускаю под балансировщика.
4. Передаю клиентам только открытый сертификат. Сверяю отпечаток, проверяю вход с новым сертификатом и убеждаюсь, что старое доверие отозвано.

При смене сертификата Kubernetes выполняю следующие команды в контексте локального кластера DocDrop.

```bash
kubectl -n docdrop-lb create secret generic docdrop-tls --from-file=site.pem=private/tls/site.pem --dry-run=client -o yaml | kubectl apply -f -
kubectl -n docdrop-lb rollout restart deployment/balance
```
