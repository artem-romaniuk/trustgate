#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    cat >&2 <<'USAGE'
Replaces Zitadel's database with a snapshot from the Storage Box.

  ./scripts/restore.sh              the latest snapshot
  ./scripts/restore.sh 4f2a9c1e     a specific snapshot (ids: ./scripts/backup.sh snapshots)

Stops Zitadel and the Login UI, restores, and starts them again. The current database is first
saved to the backup_local volume (/backups inside the backup container), so a wrong snapshot can be
undone.

Every product that signs in through TrustGate is affected: users, sessions and applications of all
organisations go back to the snapshot together.

Zitadel's data is encrypted with ZITADEL_MASTERKEY: a snapshot only restores into a stack running
with the masterkey it was taken under.
USAGE
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
esac

snapshot="${1:-latest}"
services=(zitadel-login zitadel)

docker compose exec backup trustgate-backup snapshots
echo
echo "This REPLACES Zitadel's database — for every product — with snapshot '$snapshot'."
read -r -p "Type 'zitadel' to continue: " answer
[ "$answer" = "zitadel" ] || { echo "aborted"; exit 1; }

docker compose stop "${services[@]}"
trap 'docker compose up -d "${services[@]}"' EXIT

docker compose exec backup trustgate-backup restore "$snapshot"
