#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "deploy.sh: $*" >&2; exit 1; }

case "${1:-}" in
    "") ;;
    -h|--help) echo "usage: deploy.sh — pulls the images pinned in .env and (re)starts the stack"; exit 0 ;;
    *) die "takes no arguments — versions are pinned in .env (ZITADEL_VERSION)" ;;
esac

[ -f .env ] || die "trustgate/.env is missing — copy .env.example and fill it in"

echo "images:"
docker compose config --images | sort -u | sed 's/^/  /'

docker network inspect trustgate_edge > /dev/null 2>&1 || docker network create trustgate_edge

docker compose pull --ignore-buildable
docker compose build --pull backup
docker compose up -d --remove-orphans
docker image prune -f > /dev/null
docker compose ps
