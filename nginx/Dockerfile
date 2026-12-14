FROM debian:bookworm-slim AS base
RUN apt-get update \
 && apt-get install -y --no-install-recommends nginx libnginx-mod-http-headers-more-filter openssl ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && rm -f /etc/nginx/sites-enabled/default \
 && ln -sf /dev/stdout /var/log/nginx/access.log \
 && ln -sf /dev/stderr /var/log/nginx/error.log

COPY frontend/build/ /var/www/app-frontend/build/
COPY scripts/make-dummy-secrets.sh /tmp/make-dummy-secrets.sh
RUN sed -i 's/\r$//' /tmp/make-dummy-secrets.sh \
 && sh /tmp/make-dummy-secrets.sh /var/www/app-frontend/build frontend \
 && rm /tmp/make-dummy-secrets.sh

RUN mkdir -p /var/www/acme/.well-known/acme-challenge \
 && echo "acme-test-token-ok" > /var/www/acme/.well-known/acme-challenge/test-token

EXPOSE 80 443

FROM base AS original
COPY nginx/original.conf /etc/nginx/sites-enabled/portal.conf
CMD ["nginx", "-g", "daemon off;"]

FROM base AS hardened
COPY nginx/nginx.conf /etc/nginx/nginx.conf
COPY nginx/hardened.conf /etc/nginx/conf.d/portal.conf
COPY nginx/hardening/ /etc/nginx/hardening/
COPY nginx/errors/ /usr/share/nginx/errors/
COPY nginx/docker-entrypoint.sh /docker-entrypoint.sh
RUN sed -i 's/\r$//' /docker-entrypoint.sh /etc/nginx/nginx.conf /etc/nginx/conf.d/portal.conf /etc/nginx/hardening/*.conf \
 && chmod +x /docker-entrypoint.sh \
 && mkdir -p /etc/nginx/certs
CMD ["/docker-entrypoint.sh"]
