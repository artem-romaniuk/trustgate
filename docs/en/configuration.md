# `.env` and secrets

> 🇺🇦 [Ця сторінка українською](../uk/configuration.md) · ⬆️ [Documentation index](index.md)

`trustgate/.env` is read by Compose: the domain, image tags, Zitadel's secrets, the backup
settings. Products never see it; what they need is in [Onboarding a product §9](products.md#9-what-to-hand-over).

```bash
cp .env.example .env && chmod 600 .env
```

Never commit the result. `.gitignore` covers `.env` and `secrets/`.

**Required** keys make compose fail at start-up with a message naming them (the `:?` form). The
rest have working defaults.

---

## 1. Deployment

### `TRUSTGATE_DOMAIN` — required

`trustgate.com.ua`. Zitadel's external domain: the issuer `https://<TRUSTGATE_DOMAIN>` in every
token, the console's and the Login UI's address, and the base of the generated organisation domains
(`<org>.<TRUSTGATE_DOMAIN>`). It needs an A/AAAA record pointing at this server.

The same value must be in three more places, and a mismatch shows up far from its cause:

| Where | Name there | A mismatch shows as |
|-------|-----------|---------------------|
| `edge/.env` | `TRUSTGATE_DOMAIN` | A certificate for the wrong name; products on this server cannot reach the issuer |
| Each product's API | Cloche: `AUTH_DOMAIN` in `deploy/.env` | Every token rejected with 401 |
| Each product's SPA build | Cloche: `VITE_ZITADEL_ISSUER` | Every token rejected with 401 |

Zitadel stores the domain in the instance on the first start. Treat it as permanent —
[Design §3](design.md#3-the-issuer-is-a-name).

### `POSTGRES_IMAGE`

Default `postgres:17-alpine`. Used by `zitadel-db` **and** as the base of the `backup` image, so
`pg_dump` always matches the server. A major version change needs a dump and restore —
[Upgrading §3](upgrading.md#3-postgresql-across-a-major-version).

### `TZ`

Default `Europe/Kyiv`. The timezone `backup` reads `BACKUP_SCHEDULE` in, and stamps its log lines
with.

---

## 2. Zitadel

### `ZITADEL_VERSION` — required

Pins `ghcr.io/zitadel/zitadel` and, unless `ZITADEL_LOGIN_VERSION` says otherwise, the Login UI.
[Releases](https://github.com/zitadel/zitadel/releases) · [Upgrading](upgrading.md).

### `ZITADEL_LOGIN_IMAGE` · `ZITADEL_LOGIN_VERSION`

Unset by default: `ghcr.io/zitadel/zitadel-login` at `ZITADEL_VERSION`. Set them to run a custom
Login UI build — and remember that whatever it bakes in (fonts, favicon) appears on every product's
sign-in ([Design §7](design.md#the-shared-login-ui)). A custom build must be rebuilt on each Zitadel
release; the Login UI and the server are released together.

### `ZITADEL_MASTERKEY` — required, **exactly 32 characters**

Encrypts the keys and secrets Zitadel stores in its database. Set once, **never changed**, kept
outside this server (§5). Zitadel refuses to start if the length is not exactly 32.

### `ZITADEL_LOGIN_COOKIE_SECRET` — required

Signs the Login UI's session cookie. At least 32 characters. Changing it restarts every sign-in in
progress (nobody is signed out of a product), so it is safe to rotate.

### `ZITADEL_DB_NAME` · `ZITADEL_DB_USER` · `ZITADEL_DB_PASSWORD`

Defaults `zitadel` / `zitadel` / — (password **required**). The password is embedded in a DSN:
avoid `@`, `:`, `/` and `#`. PostgreSQL reads it only when it creates the data directory, so
changing it later means `ALTER USER` inside `zitadel-db` first, then `.env`, then
`./scripts/deploy.sh`.

### `ZITADEL_ORG_NAME` · `ZITADEL_ADMIN_USERNAME` · `ZITADEL_ADMIN_PASSWORD`

Defaults `TrustGate` / `admin` / — (password **required**). The admin organisation and its first
administrator, read **only on the very first start, against an empty database**. Editing them later
does nothing.

The administrator signs in as `<ZITADEL_ADMIN_USERNAME>@<org name, lowercased>.<TRUSTGATE_DOMAIN>`
— `admin@trustgate.trustgate.com.ua` with the defaults. The password must satisfy Zitadel's default
policy (8+ characters with upper case, lower case, a digit **and a symbol**) and must be changed at
the first sign-in.

---

## 3. Backups

| Key | Default | Notes |
|-----|---------|-------|
| `STORAGEBOX_USER` | — **required** | `uXXXXXX` or a sub-account `uXXXXXX-subN` |
| `STORAGEBOX_HOST` | `<STORAGEBOX_USER>.your-storagebox.de` | Set it for a **sub-account**: the host is the *main* account's. Present but empty keeps the default |
| `STORAGEBOX_PATH` | `trustgate/restic` | The repository path, relative to the account's home. Created on the first run; becomes `RESTIC_REPOSITORY=sftp:storagebox:<path>` |
| `RESTIC_PASSWORD` | — **required** | Encrypts the repository (§5) |
| `BACKUP_SCHEDULE` | `0 2 * * *` | Five-field cron in `TZ`. 02:00, half an hour before Cloche's 02:30, so the two jobs do not hit the Storage Box together |
| `BACKUP_KEEP_DAILY` · `_WEEKLY` · `_MONTHLY` | `7` / `4` / `12` | Retention after each successful run — about a year |
| `BACKUP_PING_URL` | empty | A [healthchecks.io](https://healthchecks.io) URL: `/start`, then success or `/fail`. Strongly recommended |

Details in [Backups](backups.md).

---

## 4. Where secrets live

| Location | Contents | Mode | Committed? |
|----------|----------|------|------------|
| `trustgate/.env` | `ZITADEL_MASTERKEY`, `RESTIC_PASSWORD`, database and admin passwords, cookie secret, Storage Box account | `600` | never |
| `trustgate/secrets/storagebox/` | `id_ed25519`, `id_ed25519.pub`, `known_hosts` | dir `700`, key `600` | never |
| The `zitadel_bootstrap` volume | `login-client.pat`, the Login UI's token | — | never; a copy belongs in the password manager |
| Each product's configuration | Its service user's PAT | the product's | never |

```bash
git check-ignore -v .env secrets/storagebox/id_ed25519
```

Do not `docker compose config` into a file or a paste buffer — the output holds every resolved
secret. `docker inspect` shows a container's environment to anyone in the `docker` group; keep the
group small.

---

## 5. Secrets that must never be lost

| Secret | What it protects | If it is lost |
|--------|------------------|---------------|
| `ZITADEL_MASTERKEY` | The keys and secrets in Zitadel's database | Zitadel's data is undecryptable. Every user of every product, every session, every application is gone — the backup restores rows nobody can read |
| `RESTIC_PASSWORD` | The restic repository | Every backup ever taken is permanently unreadable. restic has no recovery path, by design |

They exist **only** in `trustgate/.env` on this server; a disk failure takes the server and the
means to restore it at once. **Put both in a password manager before the first start**, together
with the database password, the Storage Box credentials and SSH key, and the bootstrap PAT
([First start §6](first-start.md#6-keep-the-copies)). That set is what rebuilding on a new server
needs — [Backups §8](backups.md#8-disaster-recovery-on-a-new-server).

---

## 6. Generating

```bash
openssl rand -base64 32 | tr -d '/+=' | cut -c1-32
```

Thirty-two alphanumerics: satisfies every length requirement here and needs no quoting in an env
file, a DSN or a shell. `ZITADEL_ADMIN_PASSWORD` additionally needs a symbol — add one.

---

## 7. Rotating

| Secret | Rotatable? | How |
|--------|-----------|-----|
| `ZITADEL_MASTERKEY` | **No** | It decrypts data already written |
| `RESTIC_PASSWORD` | Awkwardly | `docker compose exec backup restic key add`, then `restic key remove` the old one, while the current one still works |
| `ZITADEL_LOGIN_COOKIE_SECRET` | Yes | Change, `./scripts/deploy.sh`. Sign-ins in progress start over |
| `ZITADEL_DB_PASSWORD` | Yes | `ALTER USER` in `zitadel-db`, **then** `.env`, then `./scripts/deploy.sh` |
| The bootstrap PAT | Yes | [Upgrading §4](upgrading.md#4-when-sign-in-breaks), then update the saved copy |
| A product's service user PAT | Yes | New PAT on the service user, replace it in the product, redeploy the product, delete the old PAT |
| Storage Box SSH key | Yes | New key, `install-ssh-key`, replace the file, `docker compose restart backup` |
| `ZITADEL_ADMIN_PASSWORD` | n/a | A bootstrap value. Change the password in the console |

Compose passes new `.env` values to a container only when it recreates it: `./scripts/deploy.sh`
after any change.

---

**Next:** [Upgrading and recovery](upgrading.md).
