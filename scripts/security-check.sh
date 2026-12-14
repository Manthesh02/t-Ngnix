#!/usr/bin/env bash
set -u

TARGET="${TARGET:-localhost}"
HTTP_PORT="${HTTP_PORT:-80}"
HTTPS_PORT="${HTTPS_PORT:-443}"
HTTP="http://$TARGET:$HTTP_PORT"
HTTPS="https://$TARGET:$HTTPS_PORT"
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
FAILS=0; PASSES=0

if curl -sk -o /dev/null --max-time 3 "$HTTPS/"; then BASE="$HTTPS"; else BASE="$HTTP"; fi

pass() { PASSES=$((PASSES+1)); printf '  PASS  %s\n' "$*"; }
fail() { FAILS=$((FAILS+1));  printf '  FAIL  %s\n' "$*"; }

fetch() { curl -sk --path-as-is --max-time 5 -o "$TMP" -w '%{http_code}' "$1"; }

expect_blocked() {
  local url="${2:-$BASE}$1" code
  code="$(fetch "$url")"
  if [[ "$code" =~ ^(400|403|404)$ ]] && ! grep -qE 'FAKE|Portal frontend' "$TMP"; then
    pass "$code  $1"
  else
    fail "$code  $1   (leaked: $(grep -oE 'FAKE[^ ]*|Portal frontend' "$TMP" | head -1))"
  fi
}

expect_ok() {
  local code; code="$(fetch "$BASE$1")"
  if [[ "$code" == 200 ]] && grep -q "$2" "$TMP"; then pass "$code  $1"; else fail "$code  $1 (expected 200 containing '$2')"; fi
}

echo "Target: $TARGET   app checks over: $BASE"
echo
echo "== 1. Hidden files (frontend root) =="
for p in /.env /.git/config /.git/HEAD /.htpasswd /.config.swp /.env/ "/.env?x=1" /.ENV; do expect_blocked "$p"; done

echo "== 2. Backup / dump files (frontend root) =="
for p in /config.bak /db.sql /backup.zip /index.html~ /settings.old /DB.SQL /Config.BAK; do expect_blocked "$p"; done

echo "== 3. Bypass tricks =="
for p in /%2eenv /%2Eenv /%2e%65%6e%76 /x/../.env /./.env //.env /static/../.env \
         /%2egit/config /config%2ebak /index.html%7e /..%2f.env; do expect_blocked "$p"; done

echo "== 4. Service paths =="
for p in /service-a/.env /service-a/.git/config /service-a/config.bak /service-a/db.sql \
         /service-a/backup.zip /service-a/index.html~ /service-a/settings.old /service-a/.config.swp \
         /service-a/%2eenv /service-a/x/../.env /service-a/%2e%2e/service-a/.env /service-a/%5c.env \
         /service-b/.env /service-b/.git/config /service-c/.env; do expect_blocked "$p"; done

echo "== 5. Plain HTTP is blocked too =="
for p in /.env /service-a/.env /db.sql; do expect_blocked "$p" "$HTTP"; done

echo "== 6. Legit traffic still works =="
expect_ok / "Portal frontend"
expect_ok /some/spa/route "Portal frontend"
expect_ok /static/app.js "querySelectorAll"
expect_ok /service-a/ '"service": "service-a"'
expect_ok /service-b/health '"service": "service-b"'
expect_ok /service-c/health '"service": "service-c"'
expect_ok /.well-known/acme-challenge/test-token "acme-test-token-ok"
code="$(fetch "$BASE/missing-file.php")"
[[ "$code" == 404 ]] && pass "$code  /missing-file.php (real 404, no SPA fallback)" \
                     || fail "$code  /missing-file.php (expected 404, got SPA page?)"

echo "== 7. Version / Server header =="
hdrs="$(curl -skI --max-time 5 "$BASE/")"
if grep -qiE '^server:.*[0-9]' <<<"$hdrs"; then fail "version in header: $(grep -i '^server:' <<<"$hdrs" | tr -d '\r')"
else pass "no version in headers"; fi
if grep -qi '^server:' <<<"$hdrs"; then fail "Server header present: $(grep -i '^server:' <<<"$hdrs" | tr -d '\r') (bonus)"
else pass "Server header removed (bonus)"; fi
for u in "$BASE/.env" "$BASE/missing-file.php" "$BASE/%" "$HTTP/" "$BASE/service-a"; do
  fetch "$u" >/dev/null
  if grep -qi 'nginx' "$TMP"; then fail "response body of $u mentions nginx: $(grep -oi 'nginx[^<]*' "$TMP" | head -1)"
  else pass "response body of $u does not mention nginx"; fi
done

echo "== 8. Backend ports 8002-8004 not reachable directly =="
for port in 8002 8003 8004; do
  if curl -s -o /dev/null --max-time 3 "http://$TARGET:$port/"; then fail "port $port is reachable"
  else pass "port $port refused / timed out"; fi
done

if [[ "$BASE" == https* ]]; then
  echo "== 9. HTTPS and security headers (bonus) =="
  loc="$(curl -sI --max-time 5 "$HTTP/" | tr -d '\r' | awk 'tolower($1)=="location:"{print $2}')"
  [[ "$loc" == https://* ]] && pass "HTTP redirects to HTTPS ($loc)" || fail "no HTTP->HTTPS redirect"
  for h in Strict-Transport-Security X-Frame-Options X-Content-Type-Options Content-Security-Policy Referrer-Policy; do
    grep -qi "^$h:" <<<"$hdrs" && pass "header $h" || fail "missing header $h"
  done

  echo "== 10. Rate limiting (bonus) =="
  urls=(); for _ in $(seq 60); do urls+=("$BASE/service-b/health"); done
  n429="$(curl -sk -o /dev/null -w '%{http_code}\n' "${urls[@]}" | grep -c 429)"
  (( n429 > 0 )) && pass "$n429 of 60 burst requests got 429" || fail "no 429 in 60 burst requests"
fi

echo
echo "Result: $PASSES passed, $FAILS failed"
exit "$FAILS"
