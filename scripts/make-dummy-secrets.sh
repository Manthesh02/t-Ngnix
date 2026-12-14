#!/bin/sh
set -eu

dir="$1"
label="${2:-app}"
mkdir -p "$dir/.git/refs/heads"

cat > "$dir/.env" <<EOF
# FAKE secrets for $label - for hardening tests only
APP_ENV=production
DB_HOST=db.internal
DB_USER=${label}_admin
DB_PASSWORD=FAKE-db-password-do-not-use
JWT_SECRET=FAKE-jwt-secret-do-not-use
PAYMENT_API_KEY=FAKE-payment-key-do-not-use
EOF

printf 'ref: refs/heads/main\n' > "$dir/.git/HEAD"
printf '0000000000000000000000000000000000000000\n' > "$dir/.git/refs/heads/main"
cat > "$dir/.git/config" <<EOF
[core]
	repositoryformatversion = 0
	bare = false
[remote "origin"]
	url = https://deploy-bot:FAKE-git-token-do-not-use@git.example.com/acme/$label.git
	fetch = +refs/heads/*:refs/remotes/origin/*
EOF

printf '# FAKE config backup (%s)\ndb_password = FAKE-db-password-do-not-use\n' "$label" > "$dir/config.bak"
cat > "$dir/db.sql" <<EOF
-- FAKE database dump ($label)
CREATE TABLE users (id INT, email TEXT, password_hash TEXT);
INSERT INTO users VALUES (1, 'admin@example.com', 'FAKE-hash-do-not-use');
EOF
printf 'FAKE backup archive for %s (not a real zip)\n' "$label" > "$dir/backup.zip"
printf '<!-- FAKE editor backup of index.html (%s) -->\n' "$label" > "$dir/index.html~"
printf 'FAKE vim swap file (%s)\n' "$label" > "$dir/.config.swp"
printf '# FAKE old settings (%s)\nadmin_password = FAKE-admin-password\n' "$label" > "$dir/settings.old"
printf 'admin:FAKE-htpasswd-hash\n' > "$dir/.htpasswd"

echo "dummy sensitive files created in $dir"
