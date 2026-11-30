# TrustGate — Operations Documentation

TrustGate is the identity service shared by the products on this server: one Zitadel instance, its
Login UI and its own PostgreSQL, behind the shared Caddy in `edge`, with nightly encrypted backups
to a Hetzner Storage Box. Each product is an organisation inside the instance.

> 🇺🇦 [Ця сторінка українською](../uk/index.md) · ⬆️ [README](../../README.md)

**Stack:** Docker Compose · Zitadel v4 · Login UI v2 · PostgreSQL 17 · restic
**Host:** a single Linux server with Docker Engine and the Compose plugin, and the `edge` project
in front.

---

## Table of contents

| Page | What it covers |
|------|----------------|
| [Design](design.md) | Why identity is its own project, with its own database and network; the issuer as a name; the bootstrap PAT; the masterkey; one organisation per product; the shared blast radius |
| [First start](first-start.md) | Bootstrap of the `TrustGate` admin organisation, the instance checklist, the copies to keep |
| [Onboarding a product](products.md) | Organisation, project, applications, roles, service user, project checks, branding, the edge alias, the values to hand over — with Cloche as the worked example |
| [`.env` and secrets](configuration.md) | Every variable, what breaks when it is wrong, the two secrets that must never be lost |
| [Upgrading and recovery](upgrading.md) | Version bumps, the Login UI image, PostgreSQL majors, what to do when sign-in breaks |
| [Backups](backups.md) | The restic repository, the Storage Box, restores, disaster recovery on a new server |
| [Troubleshooting](troubleshooting.md) | Symptom → cause → fix |

---

## Reading paths

**Setting it up for the first time?** [Design](design.md) → [`.env`](configuration.md) →
[Backups §3](backups.md#3-setting-up-the-storage-box) → [First start](first-start.md) →
[Onboarding a product](products.md).

**Adding a product?** [Onboarding a product](products.md).

**Something is broken?** [Troubleshooting](troubleshooting.md), then
[Upgrading and recovery §4](upgrading.md#4-when-sign-in-breaks).

---

## The rules that are never bent

| Rule | Where it is explained |
|------|-----------------------|
| `ZITADEL_MASTERKEY` and `RESTIC_PASSWORD` exist in a password manager **outside this server**. Without them the backups are waste. | [Configuration](configuration.md#5-secrets-that-must-never-be-lost) |
| `ZITADEL_MASTERKEY` is exactly 32 characters and is never changed after the first start. | [Design](design.md#5-zitadel_masterkey) |
| `TRUSTGATE_DOMAIN` is the issuer of every product's tokens. It is the same in `trustgate/.env`, `edge/.env` and every product's configuration, and it is never changed. | [Design](design.md#3-the-issuer-is-a-name) |
| A product's service user holds rights in **its own organisation only** — never an instance (`IAM_*`) role. | [Onboarding a product](products.md#5-the-service-user) |
| Every product sends its organisation scope, and registration stays disabled in the `TrustGate` organisation. | [Onboarding a product](products.md#2-the-organisation) |
| Never run `docker compose down -v` on the server. It deletes every product's users and the Login UI's bootstrap PAT. | [Backups](backups.md#6-what-is-not-backed-up) |
| An upgrade or a restore here happens to every product at once. Back up first, and tell the product owners. | [Upgrading](upgrading.md) |
| A backup that has never been restored is a hope, not a backup. | [Backups](backups.md#7-restoring) |
