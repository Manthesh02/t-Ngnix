# Nginx Hardening: Blocking `.env` and Hidden-File Access

A demo setup (3 backend services and a frontend behind Nginx), first run with the **given** config to show what is wrong with it, then **hardened**.

| | Before (given config) | After (hardened) |
|---|---|---|
| `/.env`, `/.git/config`, backups | **200**, secrets returned | 404 |
| `/service-a/.env` | **200**, secrets returned | 404 |
| `/%2eenv`, `/x/../.env` | **200**, secrets returned | 404 |
| Server header | `Server: nginx/1.22.1` | removed |
| `http://<ip>:8002` | **200** from the backend | connection refused |
| Automated checks ([scripts/security-check.sh](scripts/security-check.sh)) | 14 passed / **48 failed** | **69 passed / 0 failed** |

Full output: [docs/check-before.txt](docs/check-before.txt), [docs/check-after.txt](docs/check-after.txt), [docs/evidence-before.txt](docs/evidence-before.txt), [docs/evidence-after.txt](docs/evidence-after.txt).

---

## 1. Quick start

You need Docker with Compose v2, plus `bash` and `curl` for the test script. Tested with Docker Engine 24.0.6.

```bash
git clone https://github.com/Manthesh02/t-Ngnix.git && cd t-Ngnix
./setup.sh            # builds and starts the hardened stack, then runs all security checks
```

Then open `https://<server-ip>/`. The certificate is self-signed, so the browser warning is expected.

| Command | What it does |
|---|---|
| `./setup.sh` | Start the **hardened** stack and run the checks |
| `./setup.sh before` | Start the **original/insecure** baseline instead, for comparison |
| `./setup.sh test` | Run the checks against whatever is running |
| `./setup.sh down` | Stop and remove both stacks |
| `TARGET=<server-ip> ./scripts/security-check.sh` | Run the checks from **another machine** (this is the real port test) |

If port 80 or 443 is already taken, choose other ports. The HTTP→HTTPS redirect adjusts automatically:

```bash
HTTP_PORT=18080 HTTPS_PORT=18443 ./setup.sh
HTTP_PORT=18080 HTTPS_PORT=18443 ./scripts/security-check.sh
```

Without the script:

```bash
mkdir -p logs && docker compose up -d --build
docker compose ps          # 4 containers, services "healthy"; only nginx has ports
```

### Running on another server

This works unchanged on any Linux host with Docker (Ubuntu, Debian, cloud VMs, x86 or ARM). Check these first:

- **Ports 80/443 must be free.** Stop any Nginx or Apache already on the host (`sudo systemctl stop nginx apache2`), or set `HTTP_PORT` / `HTTPS_PORT` as shown above.
- **The cloud firewall / security group must allow 80 and 443.** Nothing is needed for 8002–8004, because those ports are never published.
- **If `./setup.sh` says "Permission denied"**, run `bash setup.sh` instead. File modes are sometimes lost depending on how the repo was cloned.
- **Hosts without IPv6** are handled automatically: the entrypoint drops the `listen [::]` lines.
- **Real domain:** start with `TLS_CN=your.domain ./setup.sh` and change `server_name` in `nginx/hardened.conf`. For a trusted certificate, replace the self-signed one with Let's Encrypt (see Limitations).
- **Without Docker** (Nginx installed directly on the VM), two changes are needed in `hardened.conf`. Point the `upstream` servers at `127.0.0.1:8002-8004` and bind the services to `127.0.0.1`. Also install the headers-more module (`libnginx-mod-http-headers-more-filter`) or remove the `more_clear_headers` line. Then use the ufw rules from section 3.4 for the ports.

## 2. Repository layout

```
docker-compose.yml           hardened stack (the deliverable)
docker-compose.before.yml    baseline: given config + ports 8002-8004 published (for comparison only)
setup.sh                     one-command setup / test / teardown
nginx/
  original.conf              the given config, unchanged except for the upstream host names
  hardened.conf              final server config (every change is explained in section 3)
  nginx.conf                 global settings: server_tokens, Server header, rate-limit zone, logs, TLS
  hardening/
    block-sensitive.conf     dotfile / backup blocking + /.well-known/ exception
    security-headers.conf    X-Frame-Options, CSP, nosniff, ...
    error-pages.conf         custom error pages that do not name the server software
  errors/                    those error pages
  docker-entrypoint.sh       generates the self-signed cert on first start
  Dockerfile                 targets: "original" and "hardened"
services/server.py           the 3 demo backends (one script, configured by env vars)
services/Dockerfile
frontend/build/              demo frontend (index.html + static/)
scripts/
  make-dummy-secrets.sh      creates FAKE .env, .git/, config.bak, db.sql, backup.zip, index.html~, .config.swp, settings.old
  security-check.sh          automated checks (69)
  evidence.sh                raw curl output for the before/after docs
docs/                        captured test output
```

**Demo apps.** Each service answers `GET /` and `GET /health` with `{"service": "service-a", "status": "ok"}`. The dummy sensitive files are created inside the frontend build folder and in the service-a and service-b folders at image build time. They are generated rather than committed because a real `.git/` folder cannot be committed inside another git repo. Every value in them is labelled `FAKE-...`.

**service-a deliberately misbehaves.** With `STATIC_FALLBACK=1` it also serves files from its own working directory. That is a common real mistake, like `express.static('.')` or `python -m http.server`. Because of it, `/service-a/.env` *really* leaks in the baseline. This shows that the Nginx rules have to protect the proxied paths too, not only the frontend root.

## 3. Problems in the given config, and what I changed

The full config is [nginx/hardened.conf](nginx/hardened.conf). Every change from the given config is explained below.

### 3.1 The `try_files … /index.html` fallback (the main trap)

- Sensitive files that exist (`.env`, `.git/config`, `db.sql`, …) are served directly by `try_files $uri` with **200**.
- Anything that does not exist also returns **200** with the frontend page, for example `/.ENV`, `/DB.SQL` or `/.git/` (directory, no index). So a naive "block" that only makes the file unreachable still answers 200. Scanners, monitoring and the reviewer's `curl -I` all see "OK".

**Fix:**
1. Regex locations return a real **404** for hidden files and backup files (see 3.2).
2. The SPA fallback now applies only to route-like paths (`/dashboard`, `/users/42`). A path that looks like a file (has an extension) must exist, or it gets a real 404 (`/missing-file.php` → 404). This is done with a named location `@spa_fallback`.

**A trap I ran into while doing this:** I first wrote the "files must exist" rule as a regex **nested inside** `location /`. Nginx checks regexes nested in the matched prefix location *before* the server-level regexes. That nested rule would therefore have won over the `.env` block and served `/.env` with 200 again. The named-location version has no such precedence problem.

### 3.2 No protection for dotfiles and backup files ([block-sensitive.conf](nginx/hardening/block-sensitive.conf))

```nginx
location ~ "[/\x5c]\." { set $blocked 1; return 404; }        # any path segment starting with "."
location ~* "(\.(bak|backup|old|orig|save|swp|swo|tmp|sql|dump|zip|tar|gz|tgz|7z|rar|env|log)|~)$" { set $blocked 1; return 404; }
```

Why this works and is hard to bypass:
- **Regex locations win over normal prefix locations.** So these rules apply both to `/` and to `/service-a/`, `/service-b/` and `/service-c/`. `/service-a/.env` never reaches the backend.
- **Nginx matches against the decoded, normalised URI.** `%2e` is decoded, `/./` and `/x/../` are resolved and `//` is merged *before* location matching. `/%2eenv`, `/%2e%65%6e%76`, `/x/../.env`, `//.env`, `/static/../.env` and `/service-a/%2e%2e/service-a/.env` all arrive as `.../.env`. Tested: all return 404.
- `\x5c` (backslash) also catches `/%5c.env`, in case a backend treats `\` as a path separator.
- `~*` is case-insensitive, so `/DB.SQL` and `/Config.BAK` are blocked too.
- **404 rather than 403**, so we do not even confirm the file exists.

**`/.well-known/` still works.** It is a `^~` prefix location, which tells Nginx to skip the regex blocks. It is therefore made safe on its own: it has its **own root** (`/var/www/acme`, not the frontend build), serves only files that exist with no SPA fallback, and has a nested regex that still blocks dotfiles and backups inside it. Tested: `/.well-known/acme-challenge/test-token` → 200; `/.well-known/.env` → 404.

The same rules are included in the **port 80** server as well, so `curl -I http://<ip>/.env` is a direct 404 and not just a redirect to HTTPS.

### 3.3 The Nginx version is visible

- `server_tokens off;` removes the version from the `Server` header and from built-in error pages.
- **Bonus:** `more_clear_headers Server;` (headers-more module) removes the `Server` header completely. This is why the image uses Debian's nginx package, which ships that module as `libnginx-mod-http-headers-more-filter`.
- The built-in error pages still print `nginx` (without a version) in the body. Custom error pages ([error-pages.conf](nginx/hardening/error-pages.conf)) replace them for 400/403/404/405/413/414/429/5xx and for the `301` redirect body. The `Location` header is kept. They are served from an `internal` location, so they cannot be requested directly.
- Backend headers: Nginx already hides the upstream `Server` header by default (the Python backend sends `Server: demo`). `X-Powered-By` is hidden explicitly.

### 3.4 Backend ports 8002–8004 are publicly reachable

**Method chosen: Docker networks. No published ports, and an `internal: true` backend network.** See [docker-compose.yml](docker-compose.yml).

- Only the Nginx container publishes ports (80/443). The service containers have **no `ports:` entry**, so nothing listens on `<host>:8002-8004` at all.
- The services are attached only to the `backend` network, which is `internal: true`. It has no route to or from outside, so the services cannot even open outbound connections. Nginx is the only container attached to both `edge` and `backend`.
- **Why this and not ufw:** Docker publishes ports by writing its own iptables NAT/FORWARD rules (the `DOCKER` chain). Those rules are evaluated *before* ufw's INPUT rules, so `ufw deny 8002` does **not** block a published container port. This is the "Docker bypasses ufw" problem. Not publishing the ports removes the problem at the root, without depending on firewall rule ordering. It is also portable: it works the same on any host with no host-specific firewall setup.
- Binding to `127.0.0.1` (the given config's assumption) does not work across containers, because `127.0.0.1` inside the Nginx container is Nginx itself. On a non-Docker host I would bind the services to `127.0.0.1` and keep ufw as a second layer.
- Extra container hardening on the services: `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges`, and a non-root user.

Defense in depth on a real VM, recommended in addition:

```bash
ufw default deny incoming && ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw enable
# If anyone ever adds "ports: 8002:8002", this still drops external traffic to it (DOCKER-USER runs before Docker's rules):
iptables -I DOCKER-USER -i eth0 -p tcp -m conntrack --ctorigdstport 8002:8004 -j DROP
```

### 3.5 Smaller issues in the given config

| Given config | Problem | Change |
|---|---|---|
| `X-Forwarded-For $proxy_add_x_forwarded_for` | Nginx is the edge proxy, so this **appends** to a client-supplied header and lets clients spoof their IP in backend logs and IP-based checks | `$remote_addr` (overwrite) |
| `proxy_http_version 1.1` without keepalive | Nginx still sent `Connection: close` and opened a new connection per request | `upstream {… keepalive 8;}` + `proxy_set_header Connection ""` |
| `server_name portal.example.com _;` | `_` is not a wildcard, just an invalid name. `default_server` is what catches other hosts | removed `_` |
| `return 301 /service-a/;` | Absolute redirect built from Nginx's own port, which breaks behind a remapped port | `absolute_redirect off;` |
| Hard-coded `127.0.0.1:800X` | Assumes host processes, and nothing enforces that they are not on `0.0.0.0` | upstreams on an internal Docker network |
| No timeouts or limits | A slow backend ties up workers for 60s | `proxy_connect_timeout 5s`, `proxy_read_timeout 30s`, client timeouts, `client_max_body_size 1m` |
| HTTP only | — | HTTPS (bonus), see below |

### 3.6 Bonus items

- **HTTPS:** a self-signed certificate is generated on first start into a Docker volume, so no private key is in the image or in git. TLS 1.2/1.3 only, and session tickets are off. Port 80 serves only `/.well-known/` and the blocks, and redirects everything else to HTTPS.
- **Security headers:** `Strict-Transport-Security`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`, `Permissions-Policy` and a strict `Content-Security-Policy`. The frontend has no inline JS or CSS, so the CSP holds. All headers use `always`, so they also appear on 404s. No `location` uses `add_header`, which would silently drop the inherited ones.
- **Rate limiting:** 10 req/s per IP with a burst of 20 on `/service-*/`, returning `429`. In the test, 37 of 60 burst requests got 429.
- **Logging blocked requests:** every blocked probe is written to `logs/blocked.log` on the host (sample: [docs/blocked-log-sample.txt](docs/blocked-log-sample.txt)). A gotcha here: an `access_log` inside the blocking location never fires. `return 404` jumps to the custom error page through an internal redirect, and Nginx logs in the *final* location. The blocking locations therefore set `$blocked 1` instead (variables survive the redirect), and `access_log … if=$blocked` logs it. This file is ready to be used by fail2ban.
- **Automated checks:** [scripts/security-check.sh](scripts/security-check.sh) runs 69 checks. Its exit code is the number of failures, so it can be used in CI.

## 4. Test commands and output

Tested on Docker Desktop (Engine 24.0.6) with `HTTP_PORT=18080 HTTPS_PORT=18443`, because port 80 was taken on the test machine. On a server with the default ports, drop the `:18080`.

### Before (given config): `./setup.sh before`

```
$ curl -I http://localhost:18080/.env
HTTP/1.1 200 OK
Server: nginx/1.22.1
Content-Type: application/octet-stream
Content-Length: 239

$ curl -I http://localhost:18080/service-a/.env
HTTP/1.1 200 OK
Server: nginx/1.22.1
Content-Length: 241

$ curl -I http://localhost:8002
HTTP/1.0 200 OK
Content-Type: application/json

$ curl --path-as-is http://localhost:18080/x/../.env
# FAKE secrets for frontend - for hardening tests only
DB_PASSWORD=FAKE-db-password-do-not-use
...
```

### After (hardened): `./setup.sh`

```
$ curl -I http://localhost:18080/.env
HTTP/1.1 404 Not Found
Content-Type: text/html
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
...                                  (no Server header)

$ curl -I http://localhost:18080/service-a/.env
HTTP/1.1 404 Not Found

$ curl -I http://localhost:8002
(no response, curl exit code 7 = connection refused)

$ curl --path-as-is http://localhost:18080/x/../.env
<h1>404 Not Found</h1>               (custom page, no server name)
```

From a separate container on another network, which simulates another machine and reaches the host through `host.docker.internal`:

```
port 8002 -> connection failed (curl exit 7)
port 8003 -> connection failed (curl exit 7)
port 8004 -> connection failed (curl exit 7)
service-a via nginx :18443 -> HTTP 200
```

### Automated checks (summary of [docs/check-after.txt](docs/check-after.txt))

```
== 1. Hidden files (frontend root)        8/8 PASS   (/.env, /.git/config, /.htpasswd, /.ENV, ...)
== 2. Backup / dump files                 7/7 PASS   (/config.bak, /db.sql, /backup.zip, /index.html~, /DB.SQL, ...)
== 3. Bypass tricks                     11/11 PASS   (/%2eenv, /%2e%65%6e%76, /x/../.env, //.env, /index.html%7e, ...)
== 4. Service paths                     15/15 PASS   (/service-a/.env, /service-a/%2eenv, /service-a/%5c.env, ...)
== 5. Plain HTTP is blocked too           3/3 PASS
== 6. Legit traffic still works           8/8 PASS   (/, SPA route, /service-a|b|c/, /.well-known/..., real 404)
== 7. Version / Server header             7/7 PASS
== 8. Ports 8002-8004 not reachable       3/3 PASS
== 9. HTTPS redirect + security headers   6/6 PASS
== 10. Rate limiting                      1/1 PASS
Result: 69 passed, 0 failed
```

The same script against the baseline: `14 passed, 48 failed` ([docs/check-before.txt](docs/check-before.txt)).

## 5. Limitations and what I would improve with more time

- **Self-signed certificate.** In production I would use Let's Encrypt (certbot with the `/var/www/acme` webroot, which is already wired up) and add OCSP stapling.
- **The extension blocklist is a denylist.** It blocks `.zip`, `.gz`, `.log` and similar on every path. If the app ever legitimately serves a `.zip` download, that path needs an explicit exception. An allowlist of the frontend's real asset types would be stricter still.
- **Unknown `Host` headers** are still served by the default server. That is intentional here so that `curl http://<ip>/` works for the reviewers. In production I would add a catch-all `default_server` that returns `444` and serve the app only for `portal.example.com`.
- **The port test from localhost proves less than a test from outside.** I tested from a separate container through the host gateway. Running `TARGET=<server-ip> ./scripts/security-check.sh` from a different machine is the real test.
- **fail2ban** is not set up. `logs/blocked.log` has a fixed, easy-to-parse format for a jail (for example, ban after 5 blocked probes in 10 minutes).
- I would also add: limiting allowed methods (`GET/HEAD/POST`), `limit_conn`, an image-scan step (Trivy) in CI, pinned base-image digests, and running the Nginx master as non-root.
