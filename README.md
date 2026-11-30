# TrustGate

The shared identity service for every product on this server: one Zitadel instance at
`https://trustgate.com.ua`, its Login UI, its own PostgreSQL, and nightly encrypted backups of that
database to a Hetzner Storage Box. Each product — Cloche today, Ledger later — gets an organisation
of its own inside the instance and signs its users in through it. TLS and the public ports belong
to the shared proxy in [`../edge`](../edge/README.md).

```bash
cd trustgate
cp .env.example .env && chmod 600 .env             # domain, Zitadel secrets, backups
mkdir -p secrets/storagebox && chmod 700 secrets   # the Storage Box key — docs/en/backups.md
./scripts/deploy.sh

cd ../edge                                          # the shared proxy, once per server
cp .env.example .env && chmod 600 .env              # ACME_EMAIL, TRUSTGATE_DOMAIN, ...
./scripts/up.sh
```

| Script | What it does |
|--------|--------------|
| `scripts/deploy.sh` | Creates the shared `trustgate_edge` network if missing, pulls the images pinned in `.env`, rebuilds `backup`, (re)starts everything. Run on every version bump. |
| `scripts/backup.sh run\|snapshots\|check` | Back up now, list snapshots, verify the repository. |
| `scripts/restore.sh [snapshot]` | Replace Zitadel's database — for every product — with a snapshot. |

## Documentation

English and Ukrainian, identical structure: **[`docs/en/index.md`](docs/en/index.md)** ·
**[`docs/uk/index.md`](docs/uk/index.md)**. The source tree carries no explanatory comments; every
rationale lives there.

| Start here | |
|------------|--|
| [Design](docs/en/design.md) | Why it is a separate project, one organisation per product, the shared blast radius |
| [First start](docs/en/first-start.md) | Bootstrap, the instance checklist, the copies to keep |
| [Onboarding a product](docs/en/products.md) | Organisation, project, applications, service user, the values a product needs |
| [`.env` and secrets](docs/en/configuration.md) | Every variable, and what must never be lost |
| [Upgrading and recovery](docs/en/upgrading.md) · [Troubleshooting](docs/en/troubleshooting.md) | Version bumps, broken sign-in, symptom → cause |
| [Backups](docs/en/backups.md) | restic on a Storage Box, restores, disaster recovery |

## What runs

```
                      :80 / :443
                          │
                 edge/caddy ── TLS (Let's Encrypt), HTTP→HTTPS      (separate project)
                          │  trustgate_edge
                   <TRUSTGATE_DOMAIN>
              ┌───────────┴─────────────┐
   /, /ui/v2/login*                everything else (h2c)
     zitadel-login ──────────────► zitadel
                                       │  internal
                                   zitadel-db ◄── backup ──► Storage Box (restic, sftp)
```

| Service | Image | Notes |
|---------|-------|-------|
| `zitadel` | `ghcr.io/zitadel/zitadel` | The identity server: OIDC, console, APIs. Plain HTTP behind Caddy, alias `trustgate-zitadel`. |
| `zitadel-login` | `ghcr.io/zitadel/zitadel-login` (override with `ZITADEL_LOGIN_IMAGE`) | Login UI v2 under `/ui/v2/login`, shared by every product. Alias `trustgate-zitadel-login`. |
| `zitadel-db` | `postgres:17-alpine` | Zitadel's database. On `internal` only. |
| `backup` | built from `./backup` | Nightly `pg_dump` (02:00) into restic on the Storage Box. |

Two networks: `edge` (the external `trustgate_edge`, shared with the `edge` project — only
`zitadel` and `zitadel-login` are on it) and `internal` (Zitadel, its database and the backup job).
No service publishes a port. Products never reach these containers directly: they call
`https://<TRUSTGATE_DOMAIN>` through Caddy, the same way a browser does.

Zitadel's logs are not shipped anywhere: `docker compose logs zitadel` here.

## Before you go live

- `ZITADEL_MASTERKEY` and `RESTIC_PASSWORD` in a password manager, off this server. Without them a
  restore is impossible — [Configuration](docs/en/configuration.md#5-secrets-that-must-never-be-lost).
- A copy of the Login UI's bootstrap PAT in the same place —
  [First start](docs/en/first-start.md#6-keep-the-copies). Without it, losing a volume locks every
  product out of sign-in.
- SMTP configured and registration disabled in the `TrustGate` organisation —
  [First start](docs/en/first-start.md).
- A backup taken, listed and restored once on purpose — [Backups](docs/en/backups.md).
- Never `docker compose down -v` on the server: it deletes the database of every product's users
  and the bootstrap PAT.
