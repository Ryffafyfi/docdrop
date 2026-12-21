FROM owasp/modsecurity-crs:nginx@sha256:254e73f5add9a16a8a18b170da893bf7604619a0ef1bf4156f9c0a20c42cbcfd
# Читаю закрытый ключ в master-процессе, запросы обрабатываю от nginx.
USER root
RUN sed -i '1i user nginx;\nload_module modules/ngx_http_js_module.so;' /etc/nginx/templates/nginx.conf.template
ENV NGINX_WORKER_PROCESSES=1 MODSEC_RULE_ENGINE=On BLOCKING_PARANOIA=1 \
    ALLOWED_METHODS="GET HEAD POST PATCH DELETE" MODSEC_RESP_BODY_ACCESS=Off \
    MODSEC_AUDIT_LOG_PARTS=AZ MODSEC_AUDIT_LOG_FORMAT=Native
COPY nginx.conf /etc/nginx/templates/conf.d/default.conf.template
COPY rules.conf /etc/nginx/templates/modsecurity.d/modsecurity-override.conf.template
COPY window.js /etc/nginx/window.js
COPY admin.html /opt/docdrop/admin.html
COPY index.html app.js qrcode.js /usr/share/nginx/html/

# Отдаём скрипты в составе страницы, чтобы открытие не расходовало два лишних запроса.
RUN cd /usr/share/nginx/html && { sed '$d' index.html; echo '</main><script>'; cat qrcode.js; echo '</script><script>'; cat app.js; echo '</script></body></html>'; } > bundle.html && mv bundle.html index.html
