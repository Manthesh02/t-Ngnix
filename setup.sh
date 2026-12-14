#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

command -v docker >/dev/null || { echo "docker is required"; exit 1; }
docker compose version >/dev/null || { echo "docker compose v2 is required"; exit 1; }

wait_http() {
  for _ in $(seq 60); do curl -s -o /dev/null --max-time 2 "http://localhost:${HTTP_PORT:-80}/" && return 0; sleep 1; done
  echo "nginx did not come up"; docker compose logs --tail 50; exit 1
}

case "${1:-up}" in
  up)
    docker compose -f docker-compose.before.yml down --remove-orphans >/dev/null 2>&1 || true
    mkdir -p logs
    docker compose up -d --build
    wait_http
    bash scripts/security-check.sh
    ;;
  before)
    docker compose down --remove-orphans >/dev/null 2>&1 || true
    docker compose -f docker-compose.before.yml up -d --build
    wait_http
    echo "Baseline running. Try: bash scripts/security-check.sh (expect FAILs)"
    ;;
  test)
    bash scripts/security-check.sh
    ;;
  down)
    docker compose down --remove-orphans
    docker compose -f docker-compose.before.yml down --remove-orphans
    ;;
  *) echo "usage: $0 [up|before|test|down]"; exit 1 ;;
esac
