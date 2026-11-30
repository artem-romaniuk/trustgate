# Бекапи

> 🇬🇧 [This page in English](../en/backups.md) · ⬆️ [Зміст документації](index.md) · ⬅️ [Оновлення й відновлення](upgrading.md)

Щоночі о 02:00 контейнер `backup` знімає дамп бази Zitadel прямо в зашифрований
[restic](https://restic.net)-репозиторій на Hetzner Storage Box, а потім застосовує ретеншн. Ця одна
база містить користувачів кожного продукту, тож це найважливіший бекап на сервері.

---

## 1. Дизайн і чому

```
zitadel-db ── pg_dump -Fc ──► restic backup --stdin ──► sftp (порт 23) ──► Storage Box
                                    │                                     trustgate/restic
                                    └─ шифрується RESTIC_PASSWORD до того, як залишить сервер
```

| Рішення | Причина |
|---------|---------|
| `pg_dump -Fc` (custom-формат) | Стиснутий, і `pg_restore` може перелічити й перевірити його, перш ніж щось чіпати |
| Потоком у restic, без тимчасового файлу | Немає вікна, коли дампу потрібне вільне місце на диску сервера |
| `--stdin-from-command` | restic сам запускає `pg_dump` і **відкидає снапшот, якщо той упав**, замість зберігати обрізаний дамп, який виявить себе в день, коли він знадобиться |
| restic, а не `rsync` дампів | Шифрування на клієнті, дедуплікація між ночами, перевірка цілісності |
| Тег `zitadel`, `--host trustgate` | Стабільний ключ групування для ретеншну, незалежний від hostname контейнера |
| Власний репозиторій (`trustgate/restic`) і пароль | Відновлення, prune чи втрата ключа репозиторію одного проєкту ніколи не зачіпає іншого. У Cloche — `cloche/restic` |
| Образ збирається `FROM ${POSTGRES_IMAGE}` | `pg_dump` завжди тієї самої мажорної версії, що й сервер; сервер новіший за клієнта — єдина комбінація, яку `pg_dump` відкидає |
| SFTP на Storage Box | Дешево, поза майданчиком, доступно з одним лише SSH-ключем |

---

## 2. Контейнер

`backup` запускає `crond` на передньому плані з рівно однією задачею. Перед цим його entrypoint:

1. Вимагає `STORAGEBOX_USER` і `STORAGEBOX_HOST`.
2. Копіює `/run/secrets/storagebox/id_ed25519` і `known_hosts` у `/root/.ssh` з правами, які приймає
   `ssh`, і завершується з повідомленням, що посилається сюди, якщо котрогось бракує або він
   порожній.
3. Пише `/root/.ssh/config` з блоком `Host storagebox`: порт 23 (SSH Storage Box),
   `StrictHostKeyChecking yes` (ключ сервера мусить збігатися з `known_hosts` — це й увесь захист від
   відправлення бекапів самозванцю) і keepalive, щоб довгий prune не відвалився за NAT. sftp-бекенд
   restic просто запускає `ssh storagebox -s sftp`.
4. Зберігає оточення контейнера в `/run/backup.env` (режим 600) і встановлює crontab
   `. /run/backup.env && trustgate-backup run`: `crond` запускає задачі з порожнім оточенням. Вивід
   іде в stdout PID 1, тож `docker compose logs backup` показує кожен запуск.

Будь-яка інша команда, ніж `crond`, виконується як є:
`docker compose run --rm backup trustgate-backup snapshots` працює.

---

## 3. Налаштування Storage Box

1. У консолі Hetzner увімкніть **SSH support** на Storage Box. Краще — **субакаунт**, обмежений
   одним каталогом лише для TrustGate: тоді ключ у цьому контейнері не дістанеться бекапів Cloche чи
   чогось іншого, що там лежить, і навпаки.

2. На сервері:

   ```bash
   cd trustgate
   mkdir -p secrets/storagebox && chmod 700 secrets
   ssh-keygen -t ed25519 -N '' -C trustgate-backup -f secrets/storagebox/id_ed25519

   # Один раз питає пароль Storage Box; встановлює ключ для портів 22 і 23.
   cat secrets/storagebox/id_ed25519.pub \
     | ssh -p 23 uXXXXXX-subN@uXXXXXX.your-storagebox.de install-ssh-key

   ssh-keyscan -p 23 uXXXXXX.your-storagebox.de > secrets/storagebox/known_hosts
   ```

   **Порівняйте відсканований ключ з відбитками, які публікує Hetzner**, перш ніж йому довіряти.
   `known_hosts`, заповнений неперевіреним `ssh-keyscan`, не захищає ні від чого.

3. У `.env`:

   ```env
   STORAGEBOX_USER=uXXXXXX-subN
   STORAGEBOX_HOST=uXXXXXX.your-storagebox.de   # субакаунт використовує хост ОСНОВНОГО акаунта
   STORAGEBOX_PATH=trustgate/restic
   RESTIC_PASSWORD=<згенерований>
   ```

   **Збережіть `RESTIC_PASSWORD` у менеджері паролів, поруч із `ZITADEL_MASTERKEY`.** Без нього кожен
   снапшот назавжди нечитабельний.

4. Задеплойте і зніміть перший бекап:

   ```bash
   ./scripts/deploy.sh
   ./scripts/backup.sh run          # перший запуск ініціалізує репозиторій
   ./scripts/backup.sh snapshots
   ```

5. Рекомендовано: задайте `BACKUP_PING_URL` — перевірку [healthchecks.io](https://healthchecks.io).
   Задача пінгує `<url>/start`, потім `<url>` при успіху або `<url>/fail` при збої. Бекап, за яким
   ніхто не стежить, ламається мовчки.

---

## 4. Нічний запуск

`trustgate-backup run`:

1. Пінгує `/start` і ставить `EXIT`-trap, що пінгує `/fail`, — *будь-який* збій звітує як збій.
2. Ініціалізує репозиторій, якщо `restic cat config` його не знаходить.
3. Пускає `pg_dump` потоком у снапшот з тегом `zitadel`, файл `zitadel.dump`.
4. `restic forget --host trustgate --group-by host,tags --keep-daily … --keep-weekly …
   --keep-monthly … --prune` — типово 7 щоденних, 4 щотижневих, 12 щомісячних: приблизно рік.
5. Знімає trap, пінгує успіх.

---

## 5. Перевірка

```bash
./scripts/backup.sh snapshots
./scripts/backup.sh check                # перечитує 5% збережених даних і перевіряє їх
docker compose logs backup | tail -40
```

Запускайте `check` **щомісяця**: дешево, і він ловить bit rot та обрізані завантаження раніше, ніж
їх зловить відновлення.

---

## 6. Що не бекапиться

| Не бекапиться | Чому це нормально |
|---------------|-------------------|
| `zitadel_bootstrap` (PAT Login UI) | Токен живе в базі; файл відновлюється з копії в менеджері паролів — [Перший запуск §6](first-start.md#6-збережіть-копії) |
| `.env`, `secrets/` | **Це на вас.** Їх немає ні в репозиторії, ні в бекапах: копія має бути в менеджері паролів |
| Логи | `docker compose logs` тримає останні 50 МБ на контейнер |
| TLS-сертифікати | Належать `edge`; перевидаються автоматично |

---

## 7. Відновлення

```bash
./scripts/backup.sh snapshots          # оберіть id або latest
./scripts/restore.sh                   # останній
./scripts/restore.sh 4f2a9c1e          # конкретний
```

**Це відкочує користувачів, сесії, застосунки й налаштування всіх продуктів разом.** Користувач,
що зареєструвався в будь-якому продукті після снапшоту, зникає; пароль, змінений після нього,
повертається до старого. Попередьте про це.

`restore.sh` показує снапшоти, просить ввести `zitadel`, а тоді:

1. **Зупиняє `zitadel-login` і `zitadel`** — відновлення під живим записувачем дає базу, що не
   відповідає ні снапшоту, ні попередньому стану.
2. **Спершу отримує й перевіряє архів**: `restic dump` у `/backups/incoming-…`, потім
   `pg_restore --list`. Помилка в id чи обрізане завантаження падає **тут**, а поточна база
   недоторкана.
3. **Зберігає поточну базу** в `/backups/pre-restore-zitadel-<timestamp>.dump` у томі `backup_local`
   — шлях назад, якщо обрано не той снапшот.
4. **Видаляє і створює базу наново**, потім відновлює в неї. `pg_restore --clean` залишив би кожен
   об'єкт, який є в поточній базі, але бракує в дампі, — таблицю, додану пізнішою версією Zitadel, —
   і дав би схему, якій не відповідає жодна версія.
5. **Знову запускає обидва сервіси**, з trap, який виконується хоч би що сталося. Якщо відновлення
   впало, база може бути порожньою; pre-restore-дамп — шлях назад.

`zitadel` на старті виконує кроки налаштування, що очікують, тож снапшот зі старішої версії Zitadel
мігрується вперед. Зворотне — снапшот з **новішої** версії на старіший образ — не підтримується:
відновлюйте з версією, під якою знято снапшот, або новішою.

Мастер-ключ має бути тим, під яким знято снапшот.

### Після відновлення

Pre-restore-копії не ротуються. Видаліть їх, коли переконаєтеся, що все гаразд:

```bash
docker compose exec backup ls -la /backups
docker compose exec backup sh -c 'rm /backups/pre-restore-*'
```

Щоб скасувати відновлення, страхувальна копія — звичайний дамп у custom-форматі:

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

### Навчальне відновлення, яке нічого не зачіпає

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

## 8. Аварійне відновлення на новому сервері

Що потрібно мати поза сервером, і більше ніде: `.env` (передусім `ZITADEL_MASTERKEY` і
`RESTIC_PASSWORD`), SSH-ключ Storage Box або пароль акаунта, і бутстрап-PAT.

1. **Встановіть Docker**, склонуйте цей репозиторій, відновіть `.env` і `secrets/storagebox`. Якщо
   старого SSH-ключа немає, згенеруйте новий і встановіть його, як у §3.

2. **Запустіть лише базу й задачу бекапу.** Не `zitadel`: проти порожньої бази він забутстрапить
   свіжий інстанс — і запише в том PAT для *того* інстансу.

   ```bash
   docker network create trustgate_edge      # restore.sh перезапускає zitadel, якому вона потрібна
   docker compose up -d zitadel-db backup
   ./scripts/restore.sh
   ```

   `restore.sh` намагається зупинити сервіси, які не запущені; це нешкідливо. Наприкінці він
   запускає `zitadel` і `zitadel-login`; Login UI падатиме до наступного кроку.

3. **Поверніть бутстрап-PAT** ([Оновлення §4](upgrading.md#4-коли-вхід-зламався)):

   ```bash
   docker run --rm -v trustgate_zitadel_bootstrap:/bootstrap alpine \
     sh -c 'printf %s "<PAT>" > /bootstrap/login-client.pat'
   ```

4. **Запустіть усе й перенесіть DNS:**

   ```bash
   ./scripts/deploy.sh
   cd ../edge && ./scripts/up.sh
   ```

   Спрямуйте A/AAAA-запис `TRUSTGATE_DOMAIN` на новий сервер. Caddy видасть сертифікат на першому
   запиті.

**`ZITADEL_MASTERKEY` має бути тим, під яким знято снапшот.** З будь-яким іншим значенням ви
отримаєте інстанс, який стартує, показує вхід у консоль і відкидає кожен пароль.

Відпрацюйте це один раз на одноразовому сервері, перш ніж воно знадобиться.
