#!/usr/bin/env bash
# Gives the course an HTTPS certificate (Let's Encrypt) that renews by itself.
# Usage: sudo ./setup-https.sh [domain]
set -euo pipefail
cd "$(dirname "$0")"
D=${1:-networklab.api.onpointdev.site}
stop() { echo "STOP: $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || stop "run it with sudo: sudo ./setup-https.sh"
[ -f .env ] || stop "there is no .env file. Follow the install steps in README.md first."
PORT=$(sed -n 's/^WEB_PORT=//p' .env); PORT=${PORT:-8010}
curl -fsS -o /dev/null "http://127.0.0.1:$PORT" || stop "the course does not answer on port $PORT. Run: docker compose up -d --build"

IP=$(getent ahostsv4 "$D" | awk 'NR==1{print $1}' || true)
[ -n "$IP" ] || stop "$D has no DNS record yet. Add the A record in Cloudflare, wait a few minutes, then try again."
MINE=$(curl -4fsS --max-time 8 https://api.ipify.org || true)
[ -z "$MINE" ] || [ "$IP" = "$MINE" ] || stop "$D points to $IP, but this VPS is $MINE. In Cloudflare, check the address and choose DNS only (grey cloud)."

USED=$(ss -ltnpH '( sport = :80 or sport = :443 )')

if grep -q '"nginx"' <<<"$USED" && systemctl is-active -q nginx; then
  echo "Found nginx. Adding $D; your other sites are not changed."
  if [ -d /etc/nginx/sites-enabled ]; then F=/etc/nginx/sites-enabled/networklab.conf; else F=/etc/nginx/conf.d/networklab.conf; fi
  if grep -rqsF "$D" /etc/nginx/sites-enabled /etc/nginx/conf.d; then
    echo "nginx already has a site for $D. Keeping it."
  else
    cat > "$F" <<N
server {
    listen 80;
    server_name $D;

    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_set_header Host \$host;
    }
}
N
    nginx -t || { rm -f "$F"; stop "nginx refused the new file, so I removed it. Nothing changed."; }
    systemctl reload nginx
  fi
  if ! command -v certbot >/dev/null || ! certbot plugins 2>/dev/null | grep -q '\* nginx'; then
    command -v apt-get >/dev/null || stop "install certbot and its nginx plugin, then run this again."
    apt-get update -q && apt-get install -y certbot python3-certbot-nginx
  fi
  certbot --nginx -d "$D" --redirect
  certbot renew --cert-name "$D" --dry-run

elif grep -q '"caddy"' <<<"$USED" && systemctl is-active -q caddy; then
  C=/etc/caddy/Caddyfile
  echo "Found Caddy. Adding $D; your other sites are not changed."
  if ! grep -qF "$D" "$C"; then
    cp "$C" "$C.before-networklab"
    printf '\n%s {\n    reverse_proxy 127.0.0.1:%s\n}\n' "$D" "$PORT" >> "$C"
    caddy validate --config "$C" --adapter caddyfile || { cp "$C.before-networklab" "$C"; stop "Caddy refused the change, so I put the old file back."; }
  fi
  systemctl reload caddy

elif [ -z "$USED" ] || grep -q '^COMPOSE_FILE=.*https' .env; then
  echo "Starting a Caddy container for HTTPS."
  grep -q '^DOMAIN=' .env && sed -i "s/^DOMAIN=.*/DOMAIN=$D/" .env || printf '\nDOMAIN=%s\n' "$D" >> .env
  grep -q '^COMPOSE_FILE=' .env || echo 'COMPOSE_FILE=docker-compose.yml:docker-compose.https.yml' >> .env
  docker compose up -d

else
  echo "$USED"
  stop "another program uses port 80 or 443 (see the lines above). Nothing was changed."
fi

echo "Checking https://$D ..."
for _ in $(seq 12); do
  if curl -fsS -o /dev/null "https://$D"; then echo "Done: https://$D works with a valid certificate."; exit 0; fi
  sleep 5
done
stop "HTTPS does not answer yet. Check that the firewall allows ports 80 and 443, then look at the messages above."
