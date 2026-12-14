#!/bin/sh
set -eu
cd "$(dirname "$0")"
mode=${1:-local}
if [ ! -f .env ]; then
  echo "Copy cloud.env.example to .env and configure it first." >&2
  exit 1
fi
chmod 600 .env
case "$mode" in
  local) set -- -f compose.yaml ;;
  https)
    if ! grep -Eq '^SITE_DOMAIN=([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}$' .env; then
      echo "SITE_DOMAIN must be a DNS hostname without protocol or path." >&2
      exit 1
    fi
    set -- -f compose.yaml -f compose.https.yaml ;;
  *) echo "Usage: sh deploy.sh [local|https]" >&2; exit 2 ;;
esac
docker compose "$@" config -q
docker compose "$@" up -d --build --wait --wait-timeout 150
docker compose "$@" exec -T demo node demo/check.mjs
if grep -Eq '^REDIS_URL=.+' .env; then
  docker compose "$@" exec -T demo node demo/probe-redis.mjs
fi
if [ "$mode" = https ]; then
  domain=$(sed -n 's/^SITE_DOMAIN=//p' .env | tr -d '\r')
  docker compose "$@" exec -T demo node demo/check.mjs "https://$domain"
fi
docker compose "$@" ps
