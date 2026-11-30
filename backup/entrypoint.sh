#!/bin/sh
set -eu

: "${STORAGEBOX_USER:?}" "${STORAGEBOX_HOST:?}"

src=/run/secrets/storagebox
mkdir -p /root/.ssh
chmod 700 /root/.ssh
if [ ! -s "$src/id_ed25519" ] || [ ! -s "$src/known_hosts" ]; then
    echo "[backup] $src/id_ed25519 and $src/known_hosts are required — see docs/en/backups.md" >&2
    exit 1
fi
install -m 600 "$src/id_ed25519" /root/.ssh/id_ed25519
install -m 644 "$src/known_hosts" /root/.ssh/known_hosts

cat > /root/.ssh/config <<CONF
Host storagebox
    HostName ${STORAGEBOX_HOST}
    User ${STORAGEBOX_USER}
    Port 23
    IdentityFile /root/.ssh/id_ed25519
    IdentitiesOnly yes
    StrictHostKeyChecking yes
    ServerAliveInterval 60
    ServerAliveCountMax 240
CONF
chmod 600 /root/.ssh/config

if [ "${1:-crond}" != "crond" ]; then
    exec "$@"
fi

export -p > /run/backup.env
chmod 600 /run/backup.env

schedule="${BACKUP_SCHEDULE:-0 2 * * *}"
echo "$schedule . /run/backup.env && /usr/local/bin/trustgate-backup run > /proc/1/fd/1 2>&1" > /etc/crontabs/root
echo "[backup] schedule: $schedule ($TZ); repository: $RESTIC_REPOSITORY"

exec crond -f -l 6
