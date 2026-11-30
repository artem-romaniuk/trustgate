# Upgrading and recovery

> 🇺🇦 [Ця сторінка українською](../uk/upgrading.md) · ⬆️ [Documentation index](index.md) · ⬅️ [`.env` and secrets](configuration.md)

Everything on this page happens to **every product at once**: one instance serves them all
([Design §9](design.md#9-the-shared-blast-radius)). Tell the product owners before an upgrade, and
pick a quiet hour for all of them.

---

## 1. Before anything

```bash
./scripts/backup.sh run
./scripts/backup.sh snapshots      # the snapshot you just took is listed
```

A failed upgrade is undone by restoring that snapshot and putting the old version back — which
works only because the masterkey has not changed.

---

## 2. Upgrading Zitadel

```bash
# edit .env: ZITADEL_VERSION=vX.Y.Z
./scripts/deploy.sh
docker compose logs -f zitadel
```

`start-from-init` is idempotent: against an initialised database it runs only the pending setup
steps, so it is also what migrates the schema for the new version. `zitadel-login` follows
`ZITADEL_VERSION` and is upgraded in the same step — the two are released together.

**One minor line at a time** is the safe cadence; read the release notes for anything marked
breaking. Zitadel does not support skipping major versions.

**A custom Login UI** (`ZITADEL_LOGIN_IMAGE`) is pinned by `ZITADEL_LOGIN_VERSION`. Build it from the
same upstream release first and bump both together; a Login UI from an older release talking to a
newer server is untested by anyone.

After the upgrade, sign in to one product of each kind (web, mobile) and to the console.

### Rolling back

```bash
# edit .env: ZITADEL_VERSION=<the previous version>
./scripts/restore.sh <the snapshot from §1>
./scripts/deploy.sh
```

Putting the old version back without the restore is not enough: the new version has already
migrated the schema, and the old one does not know how to read it.

---

## 3. PostgreSQL across a major version

A new major version cannot open the old data directory, so the upgrade goes through the backup:

```bash
./scripts/backup.sh run
./scripts/backup.sh snapshots            # verify the fresh snapshot is there BEFORE the next step
docker compose down                      # no -v
docker volume rm trustgate_zitadel_db_data

# edit .env: POSTGRES_IMAGE=postgres:18-alpine
docker compose build --pull backup       # pg_dump/pg_restore move with it
docker compose up -d zitadel-db backup
./scripts/restore.sh
./scripts/deploy.sh
```

Sign-in is down for every product from `down` to the end. Minor bumps (`17.4` → `17.6`) need none
of this: change the tag and `./scripts/deploy.sh`.

---

## 4. When sign-in breaks

### The Login UI returns 500 or cannot reach the API

`zitadel-login` authenticates to `zitadel` with the PAT in the `zitadel_bootstrap` volume. If the
volume was deleted — `docker compose down -v`, `docker volume rm`, a new server — the token is gone
and **does not regenerate**: the bootstrap step runs only against an empty database. Every product's
sign-in, and the console's, is broken.

**With the saved copy** ([First start §6](first-start.md#6-keep-the-copies)) — the token is in the
database, so it is valid again as soon as it is back in the file:

```bash
docker run --rm -v trustgate_zitadel_bootstrap:/bootstrap alpine \
  sh -c 'printf %s "<the PAT>" > /bootstrap/login-client.pat'
docker compose restart zitadel-login
```

(A throwaway container because the `zitadel` image has no shell, and `zitadel-login` mounts the
volume read-only.)

**Without it**, a new token has to be created for the machine user `login-client` (role
`IAM_LOGIN_CLIENT`, in the `TrustGate` organisation). The console cannot do it — it signs in through
the broken Login UI — so it takes a credential that bypasses the Login UI: the PAT of an instance
administrator's service user, if one exists.

```bash
curl -s -X POST "https://<TRUSTGATE_DOMAIN>/management/v1/users/<login-client user id>/pats" \
  -H "Authorization: Bearer <an IAM_OWNER service user's PAT>" \
  -H "x-zitadel-orgid: <TrustGate organisation id>" \
  -H "Content-Type: application/json" \
  -d '{"expirationDate":"2099-01-01T00:00:00Z"}'
```

Write the returned `token` as above, restart `zitadel-login`, and save it. If neither credential
exists, the remaining path is a restore onto an empty database
([Backups §8](backups.md#8-disaster-recovery-on-a-new-server)) — which is why the copy matters.

Upstream reference: [Login client](https://zitadel.com/docs/self-hosting/manage/login-client).

### Zitadel starts, then rejects every password

Almost always a masterkey mismatch: the database was restored from a snapshot taken under a
different `ZITADEL_MASTERKEY`. The data is intact but undecryptable. The only fix is the correct
masterkey; there is no path without it.

### The console loads but gRPC calls fail

Caddy is proxying to Zitadel without h2c. `edge/sites/trustgate.caddy` must use
`reverse_proxy h2c://trustgate-zitadel:8080`.

### A product rejects every token with 401

The issuer the product's SPA was built with, the one its API validates against, and the one Zitadel
announces differ:

```bash
curl -s https://<TRUSTGATE_DOMAIN>/.well-known/openid-configuration | grep -o '"issuer":"[^"]*"'
```

For Cloche, compare with `docker compose exec api printenv Zitadel__Issuer` in `deploy/` and the
`VITE_ZITADEL_ISSUER` the `web` image was built with. The SPA's value changes only with a rebuild.

### A product's API cannot reach the issuer

Its calls to `https://<TRUSTGATE_DOMAIN>` time out or are refused from inside the container: the
`${TRUSTGATE_DOMAIN}` alias is missing on Caddy's attachment to the product's `<app>_edge` network,
or the calling service is not on that network — [Onboarding §8](products.md#8-the-edge-alias).

### Redirect URI mismatch after a correct password

The application's redirect or post-logout URI in the console differs from what the product sends.
They are compared exactly, trailing slash included.

### A user is refused with an organisation or project error

The user belongs to another organisation — the project's **Check for project on authentication** is
doing its job. If it is a user of this product, the product is not sending its organisation scope
and the user was registered elsewhere; see the next item.

### A product's new users appear in the `TrustGate` organisation

The product is not sending `urn:zitadel:iam:org:id:<orgId>`, and registration is on in `TrustGate`.
Turn registration off there ([First start §4.3](first-start.md#43-the-trustgate-organisation)), fix
the product's scope, and move or delete the stray users.

---

**Next:** [Backups](backups.md).
