#!/usr/bin/env bash
set -euo pipefail

DEPLOY_USER="${DEPLOY_USER:-udi-deploy}"
DOMAIN="${DOMAIN:-login.udiservice.com}"
PORT="${UDI_APP_WEB_PORT:-18445}"
APP_DIR=/opt/udi/udi-app-web
RELEASE_BIN=/usr/local/sbin/udi-app-web-release
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PUB_KEY="${1:-}"

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run this script as root." >&2
  exit 1
fi

if [[ -z "$PUB_KEY" ]]; then
  echo "Usage: sudo bash setup-server.sh \"<SSH_PUBLIC_KEY>\"" >&2
  exit 1
fi

if [[ ! "$PUB_KEY" =~ ^(ssh-ed25519|ecdsa-sha2-nistp256|ssh-rsa)[[:space:]]+[A-Za-z0-9+/=]+ ]]; then
  echo "Invalid SSH public key." >&2
  exit 1
fi

if ! docker network inspect udi-edge >/dev/null 2>&1; then
  echo "Docker network 'udi-edge' does not exist yet. Create it and connect udi-backend first." >&2
  exit 1
fi

# 1. Create dedicated deploy user (no password login)
if ! id "$DEPLOY_USER" >/dev/null 2>&1; then
  useradd --create-home --shell /bin/bash "$DEPLOY_USER"
fi

# 2. Install release files under root ownership
install -d -m 0755 -o root -g root "$APP_DIR" "$APP_DIR/releases"
install -m 0644 -o root -g root "$SCRIPT_DIR/compose.yaml" "$APP_DIR/compose.yaml"
if [[ ! -f "$APP_DIR/runtime.env" ]]; then
  printf 'UDI_APP_WEB_PORT=%s\n' "$PORT" > "$APP_DIR/runtime.env"
  chmod 0600 "$APP_DIR/runtime.env"
  chown root:root "$APP_DIR/runtime.env"
fi
install -m 0755 -o root -g root "$SCRIPT_DIR/apply-release.sh" "$RELEASE_BIN"

# 3. Restrict sudo to the single release script with no arguments
SUDOERS="/etc/sudoers.d/udi-app-web"
printf '%s ALL=(root) NOPASSWD: %s ""\n' "$DEPLOY_USER" "$RELEASE_BIN" > "$SUDOERS"
chmod 0440 "$SUDOERS"
visudo -cf "$SUDOERS"

# 4. Install forced-command SSH public key
SSH_DIR="/home/$DEPLOY_USER/.ssh"
install -d -m 0700 -o "$DEPLOY_USER" -g "$DEPLOY_USER" "$SSH_DIR"
AUTH_KEYS="$SSH_DIR/authorized_keys"
LINE="command=\"sudo -n ${RELEASE_BIN}\",no-port-forwarding,no-X11-forwarding,no-agent-forwarding,no-pty ${PUB_KEY}"
touch "$AUTH_KEYS"
grep -qxF "$LINE" "$AUTH_KEYS" || printf '%s\n' "$LINE" >> "$AUTH_KEYS"
chmod 0600 "$AUTH_KEYS"
chown "$DEPLOY_USER:$DEPLOY_USER" "$AUTH_KEYS"

# 5. Prepare ACME directory and Nginx site
install -d -m 0755 /var/www/udi-acme
NGINX_AVAIL="/etc/nginx/sites-available/$DOMAIN.conf"
NGINX_ENABLED="/etc/nginx/sites-enabled/$DOMAIN.conf"
CERT="/etc/letsencrypt/live/$DOMAIN/fullchain.pem"

if [[ -f "$CERT" ]]; then
  install -m 0644 "$SCRIPT_DIR/host-nginx.conf" "$NGINX_AVAIL"
else
  cat > "$NGINX_AVAIL" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;

    location ^~ /.well-known/acme-challenge/ {
        root /var/www/udi-acme;
        try_files \$uri =404;
    }

    location / {
        return 301 https://$DOMAIN\$request_uri;
    }
}
EOF
fi

ln -sfn "$NGINX_AVAIL" "$NGINX_ENABLED"
nginx -t
systemctl reload nginx

echo ""
echo "Setup complete for user '$DEPLOY_USER' on port $PORT."
if [[ ! -f "$CERT" ]]; then
  echo "TLS certificate not found yet. After DNS points $DOMAIN to this server, run:"
  echo "  certbot certonly --webroot -w /var/www/udi-acme -d $DOMAIN"
  echo "  cp $SCRIPT_DIR/host-nginx.conf $NGINX_AVAIL && nginx -t && systemctl reload nginx"
fi
