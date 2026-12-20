# Вспомогательный образ: iptables и утилиты. Запускается с --privileged --net=host,
# поэтому меняет правила самой Docker-машины — без sudo на ноутбуке.
FROM alpine:3.20
RUN apk add --no-cache iptables conntrack-tools netcat-openbsd
COPY fw.sh hosts.txt rules.txt deny.txt /fw/
RUN sed -i 's/\r$//' /fw/*.txt
ENTRYPOINT ["sh", "/fw/fw.sh"]
