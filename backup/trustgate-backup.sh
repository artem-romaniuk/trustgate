#!/bin/sh
set -eu
set -o pipefail

usage() {
    cat >&2 <<'USAGE'
trustgate-backup — dumps, lists and restores Zitadel's database.

  trustgate-backup run                  dump the database now, then apply retention
  trustgate-backup snapshots            list what is in the repository
  trustgate-backup check                verify the repository (reads 5% of the data)
  trustgate-backup restore [snapshot]   replace the database with a snapshot (default: latest)
USAGE
}

log() { echo "[backup] $(date '+%Y-%m-%d %H:%M:%S') $*"; }

TAG=zitadel
export PGPASSWORD="$DB_PASSWORD"

notify() {
    [ -n "${BACKUP_PING_URL:-}" ] || return 0
    wget -q -T 10 -O /dev/null "${BACKUP_PING_URL}$1" || log "ping to ${BACKUP_PING_URL}$1 failed"
}

ensure_repository() {
    if ! restic cat config > /dev/null 2>&1; then
        log "no repository at $RESTIC_REPOSITORY yet — initialising"
        restic init
    fi
}

run() {
    notify /start
    trap 'notify /fail' EXIT
    ensure_repository
    log "dumping $DB_NAME@$DB_HOST"
    restic backup --host trustgate --tag "$TAG" \
        --stdin-from-command --stdin-filename "$TAG.dump" -- \
        pg_dump -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME" -Fc --no-owner --no-privileges
    log "applying retention: ${BACKUP_KEEP_DAILY} daily, ${BACKUP_KEEP_WEEKLY} weekly, ${BACKUP_KEEP_MONTHLY} monthly"
    restic forget --host trustgate --group-by host,tags \
        --keep-daily "$BACKUP_KEEP_DAILY" --keep-weekly "$BACKUP_KEEP_WEEKLY" \
        --keep-monthly "$BACKUP_KEEP_MONTHLY" --prune
    trap - EXIT
    notify ""
    log "done"
}

restore() {
    snapshot="${1:-latest}"
    stamp="$(date '+%Y%m%d-%H%M%S')"

    incoming="/backups/incoming-$TAG-$stamp.dump"
    trap 'rm -f "$incoming"' EXIT
    log "fetching snapshot $snapshot"
    restic dump --tag "$TAG" "$snapshot" "/$TAG.dump" > "$incoming"
    pg_restore --list "$incoming" > /dev/null

    safety="/backups/pre-restore-$TAG-$stamp.dump"
    log "saving the current database to $safety"
    pg_dump -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME" -Fc --no-owner --no-privileges -f "$safety"

    log "recreating database $DB_NAME"
    psql -h "$DB_HOST" -U "$DB_USER" -d postgres -v ON_ERROR_STOP=1 \
        -c "DROP DATABASE IF EXISTS \"$DB_NAME\" WITH (FORCE)" \
        -c "CREATE DATABASE \"$DB_NAME\" OWNER \"$DB_USER\""

    log "restoring snapshot $snapshot"
    pg_restore -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME" \
        --no-owner --no-privileges --role="$DB_USER" --exit-on-error "$incoming"
    log "restored from $snapshot (previous state kept in $safety)"
}

case "${1:-}" in
    run)       run ;;
    snapshots) restic snapshots --tag "$TAG" ;;
    check)     restic check --read-data-subset=5% ;;
    restore)   shift; restore "$@" ;;
    *)         usage; exit 2 ;;
esac
