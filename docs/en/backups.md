# Backups

> 🇺🇦 [Ця сторінка українською](../uk/backups.md) · ⬆️ [Documentation index](index.md) · ⬅️ [Upgrading and recovery](upgrading.md)

Every night at 02:00 the `backup` container dumps Zitadel's database straight into an encrypted
[restic](https://restic.net) repository on a Hetzner Storage Box, then applies retention. That one
database holds every product's users, so this is the backup that matters most on the server.

---

## 1. The design, and why

```
zitadel-db ── pg_dump -Fc ──► restic backup --stdin ──► sftp (port 23) ──► Storage Box
                                    │                                     trustgate/restic
                                    └─ encrypted with RESTIC_PASSWORD before it leaves the server
```

| Decision | Reason |
|----------|--------|
| `pg_dump -Fc` (custom format) | Compressed, and `pg_restore` can list and verify it before touching anything |
| Streamed into restic, no temporary file | No window where the dump needs free disk on the server |
| `--stdin-from-command` | restic runs `pg_dump` itself and **discards the snapshot if it fails**, instead of saving a truncated dump that only reveals itself on the day it is needed |
| restic, not `rsync` of dumps | Client-side encryption, deduplication between nights, integrity checking |
| Tag `zitadel`, `--host trustgate` | A stable grouping key for retention, independent of the container's hostname |
| Its own repository (`trustgate/restic`) and password | Restoring, pruning or losing the key of one project's repository never touches another's. Cloche's is `cloche/restic` |
| The image is built `FROM ${POSTGRES_IMAGE}` | `pg_dump` always matches the server's major version; a server newer than the client is the one combination `pg_dump` refuses |
| SFTP to a Storage Box | Cheap, off-site, reachable with nothing but an SSH key |

---

## 2. The container

`backup` runs `crond` in the foreground with exactly one job. Its entrypoint, before that:

1. Requires `STORAGEBOX_USER` and `STORAGEBOX_HOST`.
2. Copies `/run/secrets/storagebox/id_ed25519` and `known_hosts` into `/root/.ssh` with modes `ssh`
   accepts, and exits with a message pointing here if either is missing or empty.
3. Writes `/root/.ssh/config` with a `Host storagebox` block: port 23 (the Storage Box's SSH),
   `StrictHostKeyChecking yes` (the server's key must match `known_hosts` — the whole protection
   against sending backups to an impostor), and keepalives so a long prune does not idle out behind
   NAT. restic's sftp backend simply runs `ssh storagebox -s sftp`.
4. Saves the container's environment to `/run/backup.env` (mode 600) and installs the crontab
   `. /run/backup.env && trustgate-backup run`: `crond` starts jobs with an empty environment.
   Output goes to PID 1's stdout, so `docker compose logs backup` shows each run.

Any command other than `crond` is executed as given:
`docker compose run --rm backup trustgate-backup snapshots` works.

---

## 3. Setting up the Storage Box

1. In the Hetzner console, enable **SSH support** on the Storage Box. Prefer a **sub-account**
   restricted to one directory for TrustGate alone: the key in this container then cannot reach
   Cloche's backups or anything else stored there, and the reverse.

2. On the server:

   ```bash
   cd trustgate
   mkdir -p secrets/storagebox && chmod 700 secrets
   ssh-keygen -t ed25519 -N '' -C trustgate-backup -f secrets/storagebox/id_ed25519

   # Asks for the Storage Box password once; installs the key for ports 22 and 23.
   cat secrets/storagebox/id_ed25519.pub \
     | ssh -p 23 uXXXXXX-subN@uXXXXXX.your-storagebox.de install-ssh-key

   ssh-keyscan -p 23 uXXXXXX.your-storagebox.de > secrets/storagebox/known_hosts
   ```

   **Compare the scanned key with the fingerprints Hetzner publishes** before trusting it. A
   `known_hosts` filled by an unverified `ssh-keyscan` protects against nothing.

3. In `.env`:

   ```env
   STORAGEBOX_USER=uXXXXXX-subN
   STORAGEBOX_HOST=uXXXXXX.your-storagebox.de   # a sub-account uses the MAIN account's host
   STORAGEBOX_PATH=trustgate/restic
   RESTIC_PASSWORD=<generated>
   ```

   **Store `RESTIC_PASSWORD` in the password manager, next to `ZITADEL_MASTERKEY`.** Without it every
   snapshot is permanently unreadable.

4. Deploy and take the first backup:

   ```bash
   ./scripts/deploy.sh
   ./scripts/backup.sh run          # the first run initialises the repository
   ./scripts/backup.sh snapshots
   ```

5. Recommended: set `BACKUP_PING_URL` to a [healthchecks.io](https://healthchecks.io) check. The job
   pings `<url>/start`, then `<url>` on success or `<url>/fail` on failure. A backup nobody watches
   fails silently.

---

## 4. The nightly run

`trustgate-backup run`:

1. Pings `/start` and arms an `EXIT` trap that pings `/fail` — *any* failure reports as one.
2. Initialises the repository if `restic cat config` finds none.
3. Streams `pg_dump` into a snapshot tagged `zitadel`, file `zitadel.dump`.
4. `restic forget --host trustgate --group-by host,tags --keep-daily … --keep-weekly …
   --keep-monthly … --prune` — 7 daily, 4 weekly, 12 monthly by default: about a year.
5. Disarms the trap, pings success.

---

## 5. Verifying

```bash
./scripts/backup.sh snapshots
./scripts/backup.sh check                # re-reads 5% of the stored data and verifies it
docker compose logs backup | tail -40
```

Run `check` **monthly**: cheap, and it catches bit rot and truncated uploads before a restore does.

---

## 6. What is not backed up

| Not backed up | Why it is fine |
|---------------|----------------|
| `zitadel_bootstrap` (the Login UI's PAT) | The token lives in the database; the file is restored from the copy in the password manager — [First start §6](first-start.md#6-keep-the-copies) |
| `.env`, `secrets/` | **This is on you.** Not in the repository and not in the backups: a copy belongs in the password manager |
| Logs | `docker compose logs` keeps the last 50 MB per container |
| TLS certificates | Owned by `edge`; re-issued automatically |

---

## 7. Restoring

```bash
./scripts/backup.sh snapshots          # pick an id, or use latest
./scripts/restore.sh                   # latest
./scripts/restore.sh 4f2a9c1e          # a specific one
```

**This rolls back every product's users, sessions, applications and settings together.** A user who
registered in any product after the snapshot is gone; a password changed after it is back to the
old one. Announce it.

`restore.sh` lists the snapshots, asks you to type `zitadel`, then:

1. **Stops `zitadel-login` and `zitadel`** — restoring under a live writer produces a database that
   matches neither the snapshot nor the previous state.
2. **Fetches and verifies the archive first**: `restic dump` into `/backups/incoming-…`, then
   `pg_restore --list`. A mistyped id or a truncated download fails **here**, with the current
   database untouched.
3. **Saves the current database** to `/backups/pre-restore-zitadel-<timestamp>.dump` in the
   `backup_local` volume — the way back from the wrong snapshot.
4. **Drops and recreates the database**, then restores into it. `pg_restore --clean` would leave
   behind every object the current database has and the dump lacks — a table added by a later
   Zitadel version — and produce a schema no version matches.
5. **Starts both services again**, from a trap that runs whatever happened. If the restore failed,
   the database may be empty; the pre-restore dump is the way back.

`zitadel` runs its pending setup steps on start, so a snapshot from an older Zitadel version is
migrated forward. The reverse — a snapshot from a **newer** version onto an older image — is not
supported: restore with the version the snapshot was taken under, or newer.

The masterkey must be the one the snapshot was taken under.

### After a restore

The pre-restore copies are not rotated. Remove them when satisfied:

```bash
docker compose exec backup ls -la /backups
docker compose exec backup sh -c 'rm /backups/pre-restore-*'
```

To undo a restore, the safety copy is a plain custom-format dump:

```bash
docker compose stop zitadel-login zitadel
docker compose exec backup sh -c '
  export PGPASSWORD=$DB_PASSWORD
  psql -h $DB_HOST -U $DB_USER -d postgres -v ON_ERROR_STOP=1 \
    -c "DROP DATABASE IF EXISTS \"$DB_NAME\" WITH (FORCE)" \
    -c "CREATE DATABASE \"$DB_NAME\" OWNER \"$DB_USER\"" &&
  pg_restore -h $DB_HOST -U $DB_USER -d $DB_NAME \
    --no-owner --no-privileges --role=$DB_USER --exit-on-error /backups/pre-restore-zitadel-<stamp>.dump'
docker compose up -d zitadel zitadel-login
```

### A restore drill that touches nothing

```bash
docker compose exec backup sh -c 'restic dump --tag zitadel latest /zitadel.dump > /backups/check.dump'
docker compose exec backup pg_restore --list /backups/check.dump | head
docker compose exec backup sh -c '
  export PGPASSWORD=$DB_PASSWORD
  createdb -h $DB_HOST -U $DB_USER zitadel_check &&
  pg_restore -h $DB_HOST -U $DB_USER -d zitadel_check --no-owner --no-privileges /backups/check.dump &&
  psql -h $DB_HOST -U $DB_USER -d zitadel_check -c "\dn" &&
  dropdb -h $DB_HOST -U $DB_USER zitadel_check && rm /backups/check.dump'
```

---

## 8. Disaster recovery on a new server

What you need off the server, and nowhere else: `.env` (above all `ZITADEL_MASTERKEY` and
`RESTIC_PASSWORD`), the Storage Box SSH key or its account password, and the bootstrap PAT.

1. **Install Docker**, clone this repository, restore `.env` and `secrets/storagebox`. Without the
   old SSH key, generate a new one and install it as in §3.

2. **Start only the database and the backup job.** Not `zitadel`: against an empty database it would
   bootstrap a fresh instance — and write a PAT for *that* instance into the volume.

   ```bash
   docker network create trustgate_edge      # restore.sh restarts zitadel, which needs it
   docker compose up -d zitadel-db backup
   ./scripts/restore.sh
   ```

   `restore.sh` tries to stop services that are not running; that is harmless. It starts `zitadel`
   and `zitadel-login` at the end; the Login UI will fail until the next step.

3. **Put the bootstrap PAT back** ([Upgrading §4](upgrading.md#4-when-sign-in-breaks)):

   ```bash
   docker run --rm -v trustgate_zitadel_bootstrap:/bootstrap alpine \
     sh -c 'printf %s "<the PAT>" > /bootstrap/login-client.pat'
   ```

4. **Start everything and move DNS:**

   ```bash
   ./scripts/deploy.sh
   cd ../edge && ./scripts/up.sh
   ```

   Point the A/AAAA record of `TRUSTGATE_DOMAIN` at the new server. Caddy issues a certificate on the
   first request.

**`ZITADEL_MASTERKEY` must be the one the snapshot was taken under.** With any other value you get
an instance that starts, serves the console's sign-in, and rejects every password.

Practise this once on a throwaway server before you need it.
