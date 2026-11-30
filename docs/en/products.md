# Onboarding a product

> 🇺🇦 [Ця сторінка українською](../uk/products.md) · ⬆️ [Documentation index](index.md) · ⬅️ [First start](first-start.md)

Every product that signs its users in through TrustGate gets the same set of things, all inside an
organisation of its own. Why it is shaped this way is in [Design §7](design.md#7-one-organisation-per-product);
this page is the checklist. Cloche is the worked example in §10.

---

## 1. What a product gets

| The product gets | Lives in | §  |
|------------------|----------|----|
| An organisation | the instance | 2 |
| A project with its roles | the product's organisation | 3 |
| One application per client type (web, mobile) | the project | 4 |
| A service user with organisation rights | the product's organisation | 5 |
| Branding and message texts | the product's organisation | 6 |
| An alias on Caddy, if it runs on this server | `edge/docker-compose.yml` | 8 |

Everything below is done in the console, `https://<TRUSTGATE_DOMAIN>/ui/console`, as an instance
administrator — or, after §2, as the product's `ORG_OWNER`.

---

## 2. The organisation

**Organisations → New**, named after the product (`Cloche`, `Ledger`). Note its **organisation id**
(the organisation's settings page, or the `orgId` in the console's URL).

- Give the product's administrators **`ORG_OWNER`** in this organisation — not an instance role.
- **Login settings** of the organisation: turn **Register allowed** on if the product has
  self-service sign-up (the instance default is off — [First start §4.2](first-start.md#42-instance-defaults)),
  and set MFA, password and login methods if they differ from the instance defaults.

The product pins every sign-in to this organisation by requesting the reserved scope

```
urn:zitadel:iam:org:id:<organisation id>
```

With it, the Login UI accepts only this organisation's users, registers new ones into it and shows
its branding. Without it the request falls back to the default organisation, `TrustGate`, where
registration is off — so a product that forgot the scope fails to register anyone instead of
creating its customers among the administrators.

---

## 3. The project and its roles

Inside the organisation: **Projects → New**, named after the product. Note the **project id**.

**Roles** are whatever the product's authorisation needs (Cloche: `admin`). Users with no role are
ordinary users in a product that treats them so.

Project settings — the **General** tab:

| Setting | Recommended | Why |
|---------|-------------|-----|
| **Check for project on authentication** | **on** | Zitadel refuses a sign-in to this project's applications by a user whose organisation does not own (or has not been granted) the project. Another product's users cannot sign in here even if a request omits the organisation scope |
| **Assert roles on authentication** | as the product needs | Puts the user's roles into tokens and userinfo without the product asking. A product that requests `urn:zitadel:iam:org:projects:roles` (Cloche does) gets them either way |
| **Check authorization on authentication** | **off**, unless every user gets a role | Refuses users with no role grant in the project. A product whose ordinary users have no role — Cloche's household users — would lock all of them out |
| **Private labeling** | the project's organisation policy | Shows the product's branding from the first screen, before Zitadel knows who is signing in |

---

## 4. Applications

One application per kind of client, all in the same project.

**Web (SPA)** — type **User Agent**, authentication **PKCE**:

| Setting | Value |
|---------|-------|
| Redirect URI | the SPA's callback, e.g. `https://app.<product domain>/auth/callback` |
| Post-logout URI | e.g. `https://app.<product domain>/` |
| Auth token type | **JWT** |
| Refresh tokens | enabled |

Both URIs are compared **exactly**, trailing slash included; a mismatch surfaces as an error at the
end of an otherwise successful sign-in. Token type must be JWT if the product's API validates tokens
locally against the JWKS — opaque tokens cannot be.

**Mobile (iOS/Android)** — a second application of type **Native**, PKCE, JWT, refresh tokens,
with redirect URIs on the app's own scheme (e.g. `ua.com.cloche.app:/auth/callback`). Only a
native application may register such URIs.

Note each application's **client id**.

---

## 5. The service user

A product's backend usually needs to read or manage its own users (profiles, counts, deletion). In
the product's organisation:

1. **Users → Service users → New**. Note its **user id**.
2. In the **organisation's** managers (Administrators), add it with the role **`ORG_USER_MANAGER`**
   — or a narrower organisation role, if the product only reads.
3. **Personal access tokens → New** on the service user. Copy the token: Zitadel shows it once.

**Never** grant a product's service user an instance (`IAM_*`) role. Organisation rights are the
boundary that stops a leaked token from reaching every other product's users. A product that needs
to list users should still filter by its organisation id: even an organisation-scoped token is
answered by an instance-wide API.

---

## 6. Branding and message texts

**Branding** (the organisation's label policy): colours, logo, icon, light/dark mode. It shows on
the Login UI whenever the request carries the organisation scope. Fonts, favicon and layout come
from the Login UI image and are the same for every product —
[Design §7](design.md#the-shared-login-ui).

**Message texts**: the wording of confirmation, password-reset and other mails, per language. The
SMTP sender is instance-wide.

---

## 7. What the product's clients must do

- Request the organisation scope (§2) on every authorisation request.
- Request `urn:zitadel:iam:org:project:id:<project id>:aud` if the API accepts the project id as an
  audience, and `urn:zitadel:iam:org:projects:roles` if it reads roles.
- Validate the issuer as exactly `https://<TRUSTGATE_DOMAIN>`.
- Admit `https://<TRUSTGATE_DOMAIN>` in the SPA's Content-Security-Policy (`connect-src`): the SPA
  fetches discovery, tokens and userinfo from it.

---

## 8. The edge alias

A product on **this** server reaches the issuer through Caddy without leaving Docker. Its backend
services that call `https://<TRUSTGATE_DOMAIN>` (to fetch the JWKS, to use the service user) join
the product's own `<app>_edge` network, and Caddy's attachment to that network carries the alias
`${TRUSTGATE_DOMAIN}`. In `edge/docker-compose.yml`:

```yaml
services:
  caddy:
    networks:
      cloche:
        aliases:
          - ${TRUSTGATE_DOMAIN}
      ledger:
        aliases:
          - ${TRUSTGATE_DOMAIN}     # added when Ledger starts signing in through TrustGate
```

then `./scripts/up.sh` in `edge/`. Without the alias the product resolves the public name through
public DNS to this server's own address, which works only if the provider supports hairpin NAT, and
leaves Docker for no reason.

A product on another server needs nothing here: it reaches the public name over the internet.

---

## 9. What to hand over

| Value | Where it comes from |
|-------|---------------------|
| Issuer | `https://<TRUSTGATE_DOMAIN>` |
| Organisation id | §2 |
| Project id | §3 |
| Client id of each application | §4 |
| Service user id and PAT | §5 — the PAT is a secret; hand it over through the password manager, not chat |

---

## 10. Worked example: Cloche

| Value | Cloche API (`deploy/.app.env`) | Cloche SPA (`web` CI variables, build time) |
|-------|-------------------------------|---------------------------------------------|
| Issuer | `Zitadel__Issuer`, derived by `deploy/docker-compose.yml` from `AUTH_DOMAIN` in `deploy/.env` | `VITE_ZITADEL_ISSUER=https://trustgate.com.ua` |
| Organisation id | `Zitadel__OrganizationId` — the admin dashboard counts only this organisation's human users | `VITE_ZITADEL_ORGANIZATION_ID` — sent as the organisation scope |
| Project id | `Zitadel__ProjectId` | `VITE_ZITADEL_PROJECT_ID` |
| Web application's client id | `Zitadel__ClientId` | `VITE_ZITADEL_CLIENT_ID` |
| Native application's client id | `Zitadel__NativeClientIds__0` | the mobile build's `VITE_ZITADEL_CLIENT_ID` |
| Service user | `Zitadel__ServiceUserId`, `Zitadel__ServiceUserToken` | — |

- `AUTH_DOMAIN` in `deploy/.env` must equal `TRUSTGATE_DOMAIN` here and in `edge/.env`; the
  issuer Cloche's API validates and the one the SPA was built with must be identical, or every token
  is rejected with a uniform 401.
- Cloche's `api` and `billing` are on `cloche_edge`, where Caddy carries the `${TRUSTGATE_DOMAIN}`
  alias.
- Cloche's role is `admin`; household users have none, so **Check authorization on authentication**
  stays off.
- The service user needs `ORG_USER_MANAGER`: it reads profiles (`/auth/me`, billing notices),
  counts users and `admin` grants (the dashboard) and deletes accounts (`DELETE /auth/me`). A
  read-only role passes the API's startup check and then fails every deletion with a 503.
- The API refuses to start with a blank issuer, organisation id, project id, client id or service
  user token. The full list of console settings is in
  [`api/docs/en/08-operations/configuration.md`](../../../api/docs/en/08-operations/configuration.md) §5.

The mobile apps call Zitadel from `capacitor://localhost` (iOS) and `https://localhost` (Android);
check that the CORS preflight is answered:

```bash
curl -si -X OPTIONS "https://<TRUSTGATE_DOMAIN>/oauth/v2/token" \
  -H "Origin: capacitor://localhost" -H "Access-Control-Request-Method: POST" \
  | grep -i access-control-allow-origin
```

---

## 11. Verify

1. Open the product, sign in: the Login UI shows the product's branding.
2. Register a new user: it appears in the product's organisation, not in `TrustGate`.
3. Try a user from another organisation (e.g. the `TrustGate` admin): the sign-in is refused.
4. The product's API logs no startup warning about its service user.

---

**Next:** [`.env` and secrets](configuration.md).
