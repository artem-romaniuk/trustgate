# Design

> 🇺🇦 [Ця сторінка українською](../uk/design.md) · ⬆️ [Documentation index](index.md)

Zitadel owns identity for every product on this server: users, passwords, sessions, MFA, the OIDC
endpoints and the token signing keys. A product never stores a password and never issues a token —
it validates one, and manages its own users through a service user.

The configuration follows Zitadel's own compose example
([github.com/zitadel/zitadel](https://github.com/zitadel/zitadel), `deploy/compose`) with Caddy in
place of Traefik.

---

## 1. Why it is its own project

Zitadel used to be part of Cloche's `deploy` stack. It moved out when a second product (Ledger) was
going to need sign-in too:

- **Products release independently of identity.** A Cloche release, rollback or
  `docker compose down` in `deploy/` no longer touches the service every other product signs in
  through.
- **Identity is upgraded on its own schedule.** A Zitadel version bump is one operation here, not a
  side effect of whichever product's deploy happens to run next.
- **One instance, not one per product.** Each Zitadel needs its own database, masterkey, SMTP,
  backups and upgrades. Organisations inside one instance give the same separation of users and
  configuration for a fraction of the operations (§7).

---

## 2. Its own database and network

**Its own PostgreSQL** (`zitadel-db`). Restoring a product's database after a bad migration must not
roll back users and sessions — and a restore here must not roll back any product's data. Zitadel
also migrates its own schema during start-up, on its own schedule.

**Its own network.** `zitadel-db` and `backup` are on `internal` only. `zitadel` and
`zitadel-login` are also on `trustgate_edge`, the network the `edge` project's Caddy joins, under
the aliases `trustgate-zitadel` and `trustgate-zitadel-login`. No product is on `trustgate_edge`;
no product has a route to any of these containers.

Products reach Zitadel the way a browser does: `https://<TRUSTGATE_DOMAIN>`. A product on the same
server resolves that name to Caddy through a network alias on the product's own `<app>_edge`
network (see [Onboarding §8](products.md#8-the-edge-alias)), so the call stays inside Docker but
goes through the same TLS and the same routing as a browser's. There is no internal shortcut to get
wrong, and the server does not depend on its provider supporting hairpin NAT.

---

## 3. The issuer is a name

`https://<TRUSTGATE_DOMAIN>` — `https://trustgate.com.ua` — is the issuer in every token, in every
product's configuration and in every SPA build. Zitadel takes it from `ZITADEL_EXTERNALDOMAIN`
and stores it in the instance on the first start.

Because it is a name rather than a host, moving Zitadel to another machine later is a DNS change:
tokens, builds and client configuration all stay valid (§10). Changing the name itself is the
opposite: every product's issuer, every SPA build and every redirect would have to change with it.
Treat `TRUSTGATE_DOMAIN` as permanent.

---

## 4. How the pieces fit

| Piece | Role |
|-------|------|
| `zitadel` | The server: OIDC, the console, the gRPC/connect-web APIs. Plain HTTP behind Caddy (`--tlsMode external`), reached over h2c |
| `zitadel-login` | Login UI v2, a Next.js app under `/ui/v2/login`. Every sign-in, for every product, goes through it |
| `zitadel-db` | Its PostgreSQL |
| `zitadel_bootstrap` | A volume holding the PAT that lets the Login UI call the server's API |

The instance requires Login UI v2 (`ZITADEL_DEFAULTINSTANCE_FEATURES_LOGINV2_REQUIRED=true`), and the
OIDC and SAML login/logout URLs all point into it. The older built-in login is not used — which
also means the console itself is reached only through the Login UI.

Caddy's site file `edge/sites/trustgate.caddy` sends `/` and `/ui/v2/login*` to the Login UI and
everything else to Zitadel over `h2c://` — the console and the APIs speak gRPC, which needs HTTP/2.

### The bootstrap PAT

On the **first** init, `zitadel` creates a machine user `login-client` with the `IAM_LOGIN_CLIENT`
role in the `TrustGate` organisation and writes its personal access token to
`/zitadel/bootstrap/login-client.pat` in the `zitadel_bootstrap` volume. `zitadel-login` mounts that
volume read-only and authenticates with the token. This is why `zitadel` runs as root — it cannot
write into the shared volume otherwise — and why the PAT expires in 2099.

Deleting the volume on an initialised instance breaks sign-in for every product and **does not fix
itself**: the bootstrap step runs only against an empty database. And because the console also
signs in through the Login UI, it cannot be used to repair it. Keep a copy of the PAT —
[First start §6](first-start.md#6-keep-the-copies); recovery is in
[Upgrading and recovery §4](upgrading.md#4-when-sign-in-breaks).

---

## 5. `ZITADEL_MASTERKEY`

Exactly 32 characters, generated once, **never changed**. It encrypts the keys and secrets Zitadel
stores in its database — signing keys, client secrets, PATs.

A database backup taken under one masterkey can only be restored into a stack running with that
same masterkey. Restoring with a different one produces an instance whose rows are all present and
all undecryptable, which looks at first like a working instance that rejects every password.

Keep it in a password manager, off this server — [Configuration](configuration.md#5-secrets-that-must-never-be-lost).

---

## 6. First-instance variables

`ZITADEL_FIRSTINSTANCE_*` — the organisation name, the admin user, the admin password, the login
client — are read **only when the database is empty**. They are bootstrap inputs, not settings:
editing them on a running deployment changes nothing, and the admin password must be changed
through the console at the first sign-in (the first start requires it).

The first organisation is `TrustGate` (`ZITADEL_ORG_NAME`). It is the **admin organisation**: it
holds the instance administrators and the `login-client` machine user, and no product's users. It
is also the instance's default organisation — the one Zitadel falls back to when a sign-in names no
organisation — which is why registration is disabled in it
([First start §4.3](first-start.md#43-the-trustgate-organisation)).

---

## 7. One organisation per product

| Inside the instance | Owned by |
|---------------------|----------|
| SMTP provider, instance-wide defaults (password, lockout, login, branding) that organisations inherit | the instance, i.e. the `TrustGate` administrators |
| `TrustGate` organisation: instance administrators, `login-client` | the operators |
| One organisation per product (`Cloche`, later `Ledger`): its users, its project, applications and roles, its service user, its own policies where they differ from the defaults | the product |

Each product's organisation is a boundary:

- **Its users are its own.** A person who uses two products has two accounts, one in each
  organisation, with separate ids and passwords. A product counts and manages only its own.
- **Its service user has organisation rights only** — `ORG_USER_MANAGER` in its own organisation,
  never an `IAM_*` role. A leaked token can touch one product's users and nothing else.
- **Sign-in is pinned to it.** The product requests the reserved scope
  `urn:zitadel:iam:org:id:<orgId>`; the Login UI then accepts only that organisation's users,
  registers new ones into it and shows its branding. The project's **Check for project on
  authentication** setting enforces the same on the server side, even for a request without the
  scope.
- **Its policies are its own.** Registration, password complexity, MFA, login methods and branding
  can be set per organisation, overriding the instance defaults.

What organisations do **not** separate: the masterkey, the database, the signing keys of the
instance, the SMTP sender, the Login UI image, upgrades and restores (§9).

### The shared Login UI

One `zitadel-login` serves every product. What is per organisation — and therefore per product — is
the **label policy**: colours, logo, icon, light/dark mode. It is applied when the request carries
the organisation scope. What is baked into the Login UI image — fonts, favicon, layout, texts not
covered by Zitadel's message texts — is the same for every product.

The compose default is upstream's `ghcr.io/zitadel/zitadel-login`. `ZITADEL_LOGIN_IMAGE` and
`ZITADEL_LOGIN_VERSION` allow a custom build. The Cloche-themed fork in
[`../../../login`](../../../login/CLOCHE.md) was made when the instance served Cloche alone: its
fonts and favicon would now appear on every product's sign-in, so it must be made neutral, or
replaced, before it runs here.

---

## 8. Logs

Zitadel writes JSON logs (`ZITADEL_LOG_FORMATTER_FORMAT=json`) at `info`; the request access log
is off (`ZITADEL_LOGSTORE_ACCESS_STDOUT_ENABLED=false`) because Caddy already logs every request.
Nothing ships them anywhere: Cloche's Seq collects Cloche's services only.

```bash
docker compose logs -f zitadel zitadel-login     # here, in trustgate/
docker compose logs caddy | grep trustgate       # in edge/: the access log for TRUSTGATE_DOMAIN
```

Container logs are capped at 10 MB × 5 per container.

---

## 9. The shared blast radius

The price of one instance is that some things happen to every product at once:

| Event | Effect |
|-------|--------|
| Zitadel or the Login UI is down | Nobody can sign in, refresh a session or register — in any product. Products that validate JWTs locally keep accepting access tokens already issued until they expire |
| An upgrade | Applies to every product; a breaking change breaks all of them |
| A restore | Rolls back users, sessions and applications of **every** organisation to the snapshot |
| `ZITADEL_MASTERKEY` lost | Every product loses every user |
| An instance administrator's account is compromised | Every organisation is exposed. Keep the `IAM_OWNER`s few, all with MFA |
| SMTP misconfigured | No product's confirmation or reset mail arrives |

That is why upgrades and restores here are announced to every product's owner, why product service
users stay organisation-scoped, and why the backups are the most important thing in this project.

---

## 10. Moving to another server

Move TrustGate off this server when the products must survive this server being replaced or
compromised, or when sign-in latency starts to suffer from the products' load.

1. Run this project on the new host, behind a Caddy with the `edge/sites/trustgate.caddy` block.
2. Restore the latest snapshot there with the **same** `ZITADEL_MASTERKEY` and write the saved
   bootstrap PAT into the volume — [Backups §8](backups.md#8-disaster-recovery-on-a-new-server).
3. Switch the DNS record for `TRUSTGATE_DOMAIN`.
4. Here: stop the project, remove `sites/trustgate.caddy`, the `trustgate` network and every
   `${TRUSTGATE_DOMAIN}` alias from `edge/docker-compose.yml`. Products now reach the public name
   over the internet.

The issuer is unchanged, so no product changes anything and every token in flight stays valid.

---

**Next:** [First start](first-start.md).
