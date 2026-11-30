# First start

> 🇺🇦 [Ця сторінка українською](../uk/first-start.md) · ⬆️ [Documentation index](index.md) · ⬅️ [Design](design.md)

The first start creates an empty instance with one organisation, `TrustGate`, and its
administrator. No product can sign anyone in until it has an organisation of its own —
[Onboarding a product](products.md) — and until then a product's API logging authentication
failures is the expected state, not a broken deployment.

---

## 1. Before the first `up`

- **DNS.** An A/AAAA record for `TRUSTGATE_DOMAIN` pointing at this server.
- **`edge/.env`** has `TRUSTGATE_DOMAIN` with the same value — Caddy's site and the products' alias
  are built from it there.
- **`.env`** here, filled in — every variable is in [Configuration](configuration.md):

  ```env
  TRUSTGATE_DOMAIN=trustgate.com.ua
  ZITADEL_VERSION=v4.17.1
  ZITADEL_MASTERKEY=<exactly 32 characters>
  ZITADEL_LOGIN_COOKIE_SECRET=<32+ characters>
  ZITADEL_DB_PASSWORD=<generated>
  ZITADEL_ORG_NAME=TrustGate
  ZITADEL_ADMIN_USERNAME=admin
  ZITADEL_ADMIN_PASSWORD=<8+ chars: upper, lower, digit, symbol>
  ```

- **The Storage Box key** in `secrets/storagebox/` — [Backups §3](backups.md#3-setting-up-the-storage-box).
  `backup` exits at start-up without it.

**Store `ZITADEL_MASTERKEY` in a password manager now.** It is permanent, it encrypts everything
Zitadel keeps, and a backup cannot be restored without it.

---

## 2. Start

```bash
./scripts/deploy.sh
docker compose logs -f zitadel
cd ../edge && ./scripts/up.sh       # picks up sites/trustgate.caddy and the trustgate_edge network
```

The first start initialises the database and runs every setup step — a minute or two. Wait for
`zitadel` and `zitadel-login` to report healthy (`docker compose ps`) before going on. Caddy issues
the certificate on the first request to the name.

---

## 3. Sign in to the console

```
https://<TRUSTGATE_DOMAIN>/ui/console
```

The administrator's login name is `<ZITADEL_ADMIN_USERNAME>@<org name, lowercased>.<TRUSTGATE_DOMAIN>`
— with the defaults:

```
admin@trustgate.trustgate.com.ua
```

Sign in with `ZITADEL_ADMIN_PASSWORD`; Zitadel requires a new password immediately. Set up MFA for
this account before anything else: it is an instance owner (`IAM_OWNER`), and it can read and
change every product's users.

---

## 4. Configure the instance

In the console, in this order.

### 4.1 SMTP — do this first

**Default settings → Notification providers → SMTP provider.** The provider is **instance-wide**:
every product's confirmation and password-reset mail goes out through it, from one sender address.
Without it nobody receives a confirmation mail, and self-registration produces accounts that can
never verify. Send the test mail; Zitadel does not warn you if delivery silently fails later.

The **message texts** — what those mails say — can be overridden per organisation, so each product
can word its own.

### 4.2 Instance defaults

**Default settings** are what every organisation inherits until it sets its own. Set them to the
safe end, so that a new organisation is closed until its product opens it:

| Setting | Default to | Why |
|---------|-----------|-----|
| Login behaviour → **Register allowed** | off | A product enables registration in its own organisation, deliberately. An organisation created for a product still being set up does not accept sign-ups from the internet |
| Password complexity, lockout | your baseline | The brute-force budget of every sign-in screen |
| Domain settings → **User login must be unique** | check, before the second product | When on, a username taken in one organisation cannot be registered in another. Products whose users sign up with their email address would collide: a Cloche customer could not register in Ledger with the same address. Verify how it behaves with your products' registration before more than one of them accepts sign-ups |

### 4.3 The `TrustGate` organisation

It holds the instance administrators and `login-client`, and nothing else. It is also the default
organisation: a sign-in request that names no organisation — a product that forgot its organisation
scope — lands here. **Registration must be off in it** (inherited from §4.2, or set in the
organisation's own login settings), so that such a mistake fails loudly instead of quietly creating
a product's customers in the admin organisation.

Do not create projects or applications in it. Products live in their own organisations.

---

## 5. Administrators

Keep `IAM_OWNER` to the people who operate this server, each with MFA. Product teams get
`ORG_OWNER` in their own organisation — never an instance role — and manage their users, projects
and branding from there.

Optional: a **break-glass** service user in `TrustGate` with `IAM_OWNER` and a PAT that lives only in
the password manager. It is the one credential that reaches the API without the Login UI, and so the
way out when the Login UI's own token is lost and no copy exists —
[Upgrading §4](upgrading.md#4-when-sign-in-breaks). It can do anything an instance owner can, in
every organisation, without MFA; if you create it, guard it like the masterkey.

---

## 6. Keep the copies

Into the password manager, next to `.env`:

| What | Why |
|------|-----|
| `ZITADEL_MASTERKEY` | No restore without it |
| `RESTIC_PASSWORD` | No backup is readable without it |
| The bootstrap PAT | Without it, a lost `zitadel_bootstrap` volume locks every product — and the console — out of sign-in. The PAT itself is in the database, so after a restore the saved copy works again |

```bash
docker compose exec zitadel-login cat /zitadel/bootstrap/login-client.pat
```

(`zitadel-login` is the container with a shell; the `zitadel` image has none.)

---

## 7. Verify

```bash
docker compose ps
curl -s https://<TRUSTGATE_DOMAIN>/.well-known/openid-configuration | grep -o '"issuer":"[^"]*"'
curl -sI https://<TRUSTGATE_DOMAIN>/ui/v2/login/ | head -1
./scripts/backup.sh run && ./scripts/backup.sh snapshots
```

The issuer must be exactly `https://<TRUSTGATE_DOMAIN>`. Then onboard the first product.

---

**Next:** [Onboarding a product](products.md).
