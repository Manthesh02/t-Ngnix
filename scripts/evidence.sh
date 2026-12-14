#!/usr/bin/env bash
set -u
T="${TARGET:-localhost}"
H="http://$T:${HTTP_PORT:-80}"
S="https://$T:${HTTPS_PORT:-443}"

run() { echo "\$ $*"; "$@" 2>&1 | tr -d '\r'; echo "(exit code ${PIPESTATUS[0]})"; echo; }

run curl -sI --max-time 5 "$H/.env"
run curl -sI --max-time 5 "$H/service-a/.env"
run curl -sI --max-time 5 "http://$T:8002"
run curl -s  --max-time 5 "$H/service-a/.env"
run curl -s  --max-time 5 --path-as-is "$H/%2eenv"
run curl -s  --max-time 5 --path-as-is "$H/x/../.env"
run curl -sI --max-time 5 "$H/db.sql"
run curl -s  --max-time 5 "$H/.git/config"
run curl -s  --max-time 5 "$H/does-not-exist.php"
if curl -sk -o /dev/null --max-time 3 "$S/"; then
  run curl -skI --max-time 5 "$S/"
  run curl -skI --max-time 5 "$S/service-a/.env"
  run curl -sk  --max-time 5 "$S/service-a/health"
  run curl -sk  --max-time 5 "$S/.well-known/acme-challenge/test-token"
fi
