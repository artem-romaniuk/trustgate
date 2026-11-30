#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    cat >&2 <<'USAGE'
Backup operations, run inside the `backup` container.

  ./scripts/backup.sh run          back up Zitadel's database now
  ./scripts/backup.sh snapshots    list the snapshots
  ./scripts/backup.sh check        verify the repository on the Storage Box
USAGE
}

case "${1:-}" in
    run|snapshots|check) docker compose exec backup trustgate-backup "$@" ;;
    *) usage; exit 2 ;;
esac
