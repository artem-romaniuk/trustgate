# Troubleshooting

> 🇺🇦 [Ця сторінка українською](../uk/troubleshooting.md) · ⬆️ [Documentation index](index.md) · ⬅️ [Backups](backups.md)

Symptoms this project actually produces, and what they mean. Logs first:

```bash
docker compose ps
docker compose logs --tail 100 zitadel zitadel-login backup
```

---

## 1. Startup

### `deploy.sh` exits with “trustgate/.env is missing”

`cp .env.example .env && chmod 600 .env`, then fill it in — [Configuration](configuration.md).

### Compose exits with “set X in trustgate/.env”

A required variable is empty; the message names it. Required: `TRUSTGATE_DOMAIN`,
`ZITADEL_VERSION`, `ZITADEL_MASTERKEY`, `ZITADEL_DB_PASSWORD`, `ZITADEL_ADMIN_PASSWORD`,
`ZITADEL_LOGIN_COOKIE_SECRET`, `STORAGEBOX_USER`, `RESTIC_PASSWORD`.

### “network trustgate_edge declared as external, but could not be found”

`./scripts/deploy.sh` and `edge/scripts/up.sh` create it; a bare `docker compose up` does not.
Run one of them, or `docker network create trustgate_edge`.

### `zitadel` restarts in a loop

`docker compose logs zitadel`. In order of likelihood: `ZITADEL_MASTERKEY` is not exactly 32
characters; `zitadel-db` is unreachable or the password in `.env` no longer matches the one the data
directory was created with; a failed setup step after an upgrade — read the release notes.

### `zitadel-login` never becomes healthy

It waits for `zitadel` to be healthy first. If `zitadel` is, the Login UI's token is missing or
invalid — [Upgrading §4](upgrading.md#4-when-sign-in-breaks).

---

## 2. Routing

### `502 Bad Gateway` on `TRUSTGATE_DOMAIN`

`zitadel` or `zitadel-login` is down, or not on `trustgate_edge` under the alias Caddy uses.
`docker network inspect trustgate_edge` must list both with `trustgate-zitadel` and
`trustgate-zitadel-login`, and Caddy.

### No certificate is issued

In `edge/`, `docker compose logs -f caddy`. The DNS record for `TRUSTGATE_DOMAIN` is missing or
points elsewhere, or port 80 is not open to the whole internet.

### A product's API cannot fetch the JWKS

The `${TRUSTGATE_DOMAIN}` alias is missing on Caddy's attachment to the product's network, or the
product's service is not on that network — [Onboarding §8](products.md#8-the-edge-alias). From
inside the product's container, the name must resolve to Caddy's address on that network.

---

## 3. Sign-in

| Symptom | Cause |
|---------|-------|
| Login UI returns 500 for every product | The bootstrap PAT in `zitadel_bootstrap` is missing — [Upgrading §4](upgrading.md#4-when-sign-in-breaks) |
| Console works, gRPC calls fail | Caddy is not proxying to Zitadel over `h2c://` |
| Everything loads, every password is rejected | `ZITADEL_MASTERKEY` differs from the one the data was written under |
| A product rejects every token with 401 | Issuer mismatch between the product's build, its API and `TRUSTGATE_DOMAIN` |
| `redirect_uri` or `post_logout_redirect_uri` invalid | The application's URIs in the console differ from what the product sends, exactly |
| A product's users are refused with a project/organisation error | They belong to another organisation (**Check for project on authentication**), or the product sends the wrong organisation id |
| A product's sign-in shows no branding | The product does not send its organisation scope, or the organisation's branding is not activated |
| New users appear in `TrustGate` | A product omits its organisation scope and registration is on in `TrustGate` |
| Registration fails: the user already exists | The username is taken in another organisation and **User login must be unique** is on — [First start §4.2](first-start.md#42-instance-defaults) |
| No confirmation or reset mail, in any product | The instance SMTP provider — send the test mail from the console |
| A product's user deletion answers 503, reads work | Its service user lacks a role that may delete users — `ORG_USER_MANAGER` in its organisation |

---

## 4. Backups

### `backup` exits at start-up

```
[backup] /run/secrets/storagebox/id_ed25519 and /run/secrets/storagebox/known_hosts are required — see docs/en/backups.md
```

The key pair is missing or empty — [Backups §3](backups.md#3-setting-up-the-storage-box).

### `Host key verification failed`

`known_hosts` does not match the Storage Box's key. Re-scan it **and verify the fingerprint against
Hetzner's published list** before replacing the file; this error is what the check exists to
produce.

### `Permission denied (publickey)`

The key was not installed, or `STORAGEBOX_USER` is a sub-account while `STORAGEBOX_HOST` is not the
main account's host.

### `repository is already locked`

A previous run was killed. `docker compose exec backup restic unlock`, then run again.

### No snapshot appeared overnight

`docker compose logs backup`. Check `BACKUP_SCHEDULE` and `TZ` (the schedule is in `TZ`, not UTC)
and that the container runs — `crond` is PID 1, so a dead container means no job. This is what
`BACKUP_PING_URL` is for.

### A dump failed and there is no snapshot

Correct: `--stdin-from-command` discards the snapshot when `pg_dump` fails, rather than storing a
truncated dump.

---

## 5. Disk

```bash
docker system df
docker compose exec backup du -sh /backups              # pre-restore dumps are not rotated
docker compose exec backup du -sh /root/.cache/restic
```

Container logs are capped at 10 MB × 5 per container.

### `zitadel-db` will not start after a `POSTGRES_IMAGE` change

A new major version cannot open the old data directory; the log says so. Put the old tag back,
then upgrade through the backup — [Upgrading §3](upgrading.md#3-postgresql-across-a-major-version).
