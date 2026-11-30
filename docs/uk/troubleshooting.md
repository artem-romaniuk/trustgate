# Діагностика

> 🇬🇧 [This page in English](../en/troubleshooting.md) · ⬆️ [Зміст документації](index.md) · ⬅️ [Бекапи](backups.md)

Симптоми, які цей проєкт справді видає, і що вони означають. Спершу логи:

```bash
docker compose ps
docker compose logs --tail 100 zitadel zitadel-login backup
```

---

## 1. Старт

### `deploy.sh` завершується з «trustgate/.env is missing»

`cp .env.example .env && chmod 600 .env`, потім заповніть — [Конфігурація](configuration.md).

### Compose завершується з «set X in trustgate/.env»

Обов'язкова змінна порожня; повідомлення її називає. Обов'язкові: `TRUSTGATE_DOMAIN`,
`ZITADEL_VERSION`, `ZITADEL_MASTERKEY`, `ZITADEL_DB_PASSWORD`, `ZITADEL_ADMIN_PASSWORD`,
`ZITADEL_LOGIN_COOKIE_SECRET`, `STORAGEBOX_USER`, `RESTIC_PASSWORD`.

### «network trustgate_edge declared as external, but could not be found»

Її створюють `./scripts/deploy.sh` і `edge/scripts/up.sh`; голий `docker compose up` — ні. Запустіть
один із них або `docker network create trustgate_edge`.

### `zitadel` перезапускається по колу

`docker compose logs zitadel`. За ймовірністю: `ZITADEL_MASTERKEY` не рівно 32 символи;
`zitadel-db` недоступна або пароль у `.env` більше не збігається з тим, з яким створено каталог
даних; впав крок налаштування після оновлення — читайте release notes.

### `zitadel-login` ніяк не стає healthy

Він спершу чекає, поки `zitadel` стане healthy. Якщо `zitadel` здоровий — токена Login UI немає або
він недійсний — [Оновлення §4](upgrading.md#4-коли-вхід-зламався).

---

## 2. Маршрутизація

### `502 Bad Gateway` на `TRUSTGATE_DOMAIN`

`zitadel` чи `zitadel-login` лежить або не в `trustgate_edge` під аліасом, який використовує Caddy.
`docker network inspect trustgate_edge` має показати обидва з `trustgate-zitadel` і
`trustgate-zitadel-login`, і Caddy.

### Сертифікат не видається

В `edge/` — `docker compose logs -f caddy`. DNS-запису для `TRUSTGATE_DOMAIN` немає або він вказує
деінде, чи порт 80 не відкритий для всього інтернету.

### API продукту не може отримати JWKS

На під'єднанні Caddy до мережі продукту немає аліасу `${TRUSTGATE_DOMAIN}`, або сервіс продукту не в
цій мережі — [Підключення §8](products.md#8-аліас-в-edge). Зсередини контейнера продукту ім'я має
розв'язуватися в адресу Caddy в цій мережі.

---

## 3. Вхід

| Симптом | Причина |
|---------|---------|
| Login UI повертає 500 для кожного продукту | Бутстрап-PAT у `zitadel_bootstrap` зник — [Оновлення §4](upgrading.md#4-коли-вхід-зламався) |
| Консоль працює, gRPC-виклики падають | Caddy проксує до Zitadel не через `h2c://` |
| Усе вантажиться, кожен пароль відкинуто | `ZITADEL_MASTERKEY` не той, під яким записано дані |
| Продукт відкидає кожен токен з 401 | Розбіжність issuer між збіркою продукту, його API і `TRUSTGATE_DOMAIN` |
| `redirect_uri` чи `post_logout_redirect_uri` invalid | URI застосунку в консолі не збігаються точно з тим, що надсилає продукт |
| Користувачам продукту відмовлено з помилкою проєкту/організації | Вони з іншої організації (**Check for project on authentication**) або продукт надсилає хибний id організації |
| Вхід продукту без брендингу | Продукт не надсилає скоуп своєї організації, або брендинг організації не активовано |
| Нові користувачі з'являються в `TrustGate` | Продукт не надсилає скоуп організації, а в `TrustGate` увімкнено реєстрацію |
| Реєстрація падає: користувач уже існує | Ім'я користувача зайняте в іншій організації, і **User login must be unique** увімкнено — [Перший запуск §4.2](first-start.md#42-типові-налаштування-інстансу) |
| Немає листів підтвердження чи скидання, у жодному продукті | SMTP-провайдер інстансу — надішліть тестовий лист із консолі |
| Видалення користувача в продукті відповідає 503, читання працює | Його сервісному користувачу бракує ролі, що може видаляти користувачів, — `ORG_USER_MANAGER` у його організації |

---

## 4. Бекапи

### `backup` завершується на старті

```
[backup] /run/secrets/storagebox/id_ed25519 and /run/secrets/storagebox/known_hosts are required — see docs/en/backups.md
```

Пари ключів немає або вона порожня — [Бекапи §3](backups.md#3-налаштування-storage-box).

### `Host key verification failed`

`known_hosts` не збігається з ключем Storage Box. Перескануйте його **і звірте відбиток зі списком,
який публікує Hetzner**, перш ніж замінювати файл; саме цю помилку перевірка й має видавати.

### `Permission denied (publickey)`

Ключ не встановлено, або `STORAGEBOX_USER` — субакаунт, а `STORAGEBOX_HOST` — не хост основного
акаунта.

### `repository is already locked`

Попередній запуск було вбито. `docker compose exec backup restic unlock`, потім запустіть знову.

### За ніч снапшот не з'явився

`docker compose logs backup`. Перевірте `BACKUP_SCHEDULE` і `TZ` (розклад — у `TZ`, не в UTC) і що
контейнер працює — `crond` є PID 1, тож мертвий контейнер означає, що задачі немає. Саме для цього
є `BACKUP_PING_URL`.

### Дамп упав, і снапшоту немає

Правильно: `--stdin-from-command` відкидає снапшот, коли `pg_dump` падає, замість зберігати обрізаний
дамп.

---

## 5. Диск

```bash
docker system df
docker compose exec backup du -sh /backups              # pre-restore-дампи не ротуються
docker compose exec backup du -sh /root/.cache/restic
```

Логи контейнерів обмежені 10 МБ × 5 на контейнер.

### `zitadel-db` не стартує після зміни `POSTGRES_IMAGE`

Нова мажорна версія не відкриває старий каталог даних; лог так і каже. Поверніть старий тег, потім
оновлюйтеся через бекап — [Оновлення §3](upgrading.md#3-postgresql-через-мажорну-версію).
