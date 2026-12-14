#!/bin/sh
set -eu

CERT_DIR=/etc/nginx/certs
if [ ! -s "$CERT_DIR/selfsigned.crt" ] || [ ! -s "$CERT_DIR/selfsigned.key" ]; then
    echo "generating self-signed certificate for ${TLS_CN:-portal.example.com}"
    mkdir -p "$CERT_DIR"
    openssl req -x509 -nodes -newkey rsa:2048 -days 365 \
        -subj "/CN=${TLS_CN:-portal.example.com}" \
        -addext "subjectAltName=DNS:${TLS_CN:-portal.example.com},DNS:localhost,IP:127.0.0.1" \
        -keyout "$CERT_DIR/selfsigned.key" -out "$CERT_DIR/selfsigned.crt" 2>/dev/null
    chmod 600 "$CERT_DIR/selfsigned.key"
fi

case "${HTTPS_PORT:-443}" in
    443) suffix="" ;;
    *[!0-9]*) echo "invalid HTTPS_PORT"; exit 1 ;;
    *) suffix=":${HTTPS_PORT}" ;;
esac
printf 'map "" $https_port_suffix { default "%s"; }\n' "$suffix" > /etc/nginx/conf.d/00-https-port.conf

if [ ! -f /proc/net/if_inet6 ]; then
    echo "IPv6 not available - listening on IPv4 only"
    sed -i '/listen \[::\]/d' /etc/nginx/conf.d/portal.conf
fi

nginx -t
exec nginx -g 'daemon off;'
