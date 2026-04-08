#!/bin/bash
# SSL setup for api.pforge.org (API subdomain)
# Usage:
#   ./init-ssl.sh          # Production: Let's Encrypt cert (run on GCP VM)
#   ./init-ssl.sh --local   # Local testing: self-signed cert
set -e

DOMAIN="api.pforge.org"
EMAIL="admin@pforge.org"
# Derive the volume name from the docker compose project name
PROJECT_NAME=$(docker compose config --format json 2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin).get('name',''))" 2>/dev/null || echo "")
if [ -z "$PROJECT_NAME" ]; then
    PROJECT_NAME=$(basename "$(pwd)" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g; s/--*/-/g; s/^-//; s/-$//')
fi
CERT_VOLUME="${PROJECT_NAME}_certbot_certs"

echo "==> Stopping any running containers..."
docker compose down 2>/dev/null || true

if [ "$1" = "--local" ]; then
    echo "==> Generating self-signed certificate for local testing..."
    docker volume create "$CERT_VOLUME" 2>/dev/null || true
    docker run --rm \
        -v "$CERT_VOLUME":/etc/letsencrypt \
        alpine sh -c "
            apk add --no-cache openssl && \
            mkdir -p /etc/letsencrypt/live/$DOMAIN && \
            openssl req -x509 -nodes -days 365 \
                -newkey rsa:2048 \
                -keyout /etc/letsencrypt/live/$DOMAIN/privkey.pem \
                -out /etc/letsencrypt/live/$DOMAIN/fullchain.pem \
                -subj '/CN=$DOMAIN'
        "
    echo "==> Self-signed cert created. Starting stack (dev mode)..."
    docker compose up -d
    echo "==> Done! Test at https://localhost (you'll get a browser SSL warning, that's expected)"
else
    echo "==> Requesting certificate from Let's Encrypt (standalone mode)..."
    docker run --rm -p 80:80 \
        -v "$CERT_VOLUME":/etc/letsencrypt \
        certbot/certbot certonly \
        --standalone \
        --keep \
        -d "$DOMAIN" \
        --agree-tos \
        --no-eff-email \
        --email "$EMAIL"
    echo "==> Certificate obtained! Starting full stack (production mode)..."
    docker compose -f docker-compose.yml -f docker-compose.prod.yml up -d --build
    echo "==> Done! API should be live at https://$DOMAIN"
    echo ""
    echo "To auto-renew certs, add this cron job:"
    echo "0 3 1 * * cd $(pwd) && docker compose -f docker-compose.yml -f docker-compose.prod.yml stop nginx && docker run --rm -p 80:80 -v $CERT_VOLUME:/etc/letsencrypt certbot/certbot renew && docker compose -f docker-compose.yml -f docker-compose.prod.yml start nginx"
fi
