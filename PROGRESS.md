# Tsush1ma — журнал прогресса

Файл для продолжения работы. Обновляй его после каждого шага.

## Названия

Основное: **Tsush1ma** (Tsush1ma Jailbreak).

Другие варианты названий (если нужно выбрать другое):
- Tsush1ma JB
- Project Tsush1ma
- Tsush1ma Kit
- Tsush1ma Research
- Tsushima Break
- Tsush1ma (AltWorld rename)
- T1ma
- Tsush1ma Root

## Что это

Jailbreak-исследование для личного iPhone 13 (iPhone14,5), iOS 27.0.1, build 24A446.
Основа: data-only kernel R/W (lara-f2, ANE-эксплойт), песочница обойдена,
есть RemoteCall (инжект вызовов в SpringBoard), VFS-примитивы, HTTP-сервер логов на порту 8899.

Цель: root/запуск неподписанных бинарников (`/ctl/exec`, `/bin/df`), затем `/var/jb` и Sileo.

Устройство: `http://192.168.100.80:8899` (Wi-Fi). A15, arm64e, SPTM/PPL.
После каждой перезагрузки `kernelBase`/`kernelSlide` новые — брать из `/status.json`.

## Структура

- `src/` — исходники приложения (Swift + ObjC). C-символы (`lara_*`, `aw_*`, `ds_*`, `sbx_*`) оставлены как есть.
- `src/kexploit/` — эксплойт, kread/kwrite, оффсеты, sbx, VFS, TaskRop.
- `Config/Tsush1ma.entitlements`, `project.yml`, `.github/workflows/build-ipa.yml` — сборка.
- `research/profile-24A446.json` — подписанный профиль оффсетов для 24A446.
- `research/ctl_client.py` — Python-клиент к `/ctl/kread*`, `/ctl/kwrite*`, `/status.json`.

Bundle id: `dev.besiple.projecttsush1ma` (новая установка отдельным приложением, профиль качается заново).

## Новый репозиторий: Project Tsush1ma

Репозиторий: `https://github.com/besiple/Project-Tsush1ma.git` (remote `origin` уже переключён).
Локальная папка: `/home/cursed/Tsush1ma`.

- Исходники лежат в `src/` (раньше `lara/`), бриджинг-хедер `src/Tsush1ma-Bridging-Header.h`.
- Bundle id: `dev.besiple.projecttsush1ma` (новая установка отдельным приложением;
  старую AltWorld можно удалить; профиль оффсетов приложение скачает заново при первом запуске).
- Имя файла IPA: `Tsush1ma.ipa`, релиз: `alpha`.

## На устройстве

- Название на домашнем экране: **Tsush1ma** (bundle id прежний, обновление поверх старой установки).
- В `Documents/` приложения: логи теперь `tsush1ma.log` и `tsush1ma-research.log`.
  При первом запуске новой сборки старые `lara.log` и `research.log` автоматически переименовываются.
- `kernelcache`, `sptm.img4`, `txm.img4` не меняются — нужны для XPF и оффсетов.
- В `/status.json` поле `logPath` покажет новый путь; `/log` отдаёт `tsush1ma.log`.

## Как тестировать (рабочий цикл)

1. Правки кода → commit/push в `main` (новый репозиторий Project Tsush1ma).
2. GitHub Actions (`.github/workflows/build-ipa.yml`) собирает IPA и публикует релиз `alpha`.
3. Пользователь ставит IPA через Feather.
4. Тест через HTTP (`/ctl/...`) или `research/ctl_client.py`.

На Linux собрать iOS-приложение нельзя; можно проверить синтаксис через
`clang -target arm64-apple-ios27.0 -isysroot /home/cursed/ios-toolchain/iOS-SDKs/iPhoneOS27.0.sdk -fsyntax-only`.

## Проверено (факты)

- Эксплойт работает: `/status.json` → `exploitReady/vfsReady/sbxReady/rcReady/profileReady=true`.
- `execdiag` (после обхода sandbox):
  - `sandbox_check(process-fork) = 1` (запрет),
  - `sandbox_check(process-exec*, path) = 1` (запрет),
  - `fork()` errno=1 EPERM, `posix_spawn` rc=1 EPERM.
  Вывод: мешает не только AMFI, а активный sandbox-профиль процесса (fork/exec хуки).
- `mac_proc_enforce`/`mac_vnode_enforce` обнулять бесполезно: в релизной сборке
  `SECURITY_MAC_CHECK_ENFORCE=0`, эти переменные не читаются. Сбрасываются после перезагрузки.
- Запись в RO-страницы/зоны ядра (SPTM/PPL) через kwrite даёт panic.
  `get_thread_ro()` делает `zone_require_ro(ZONE_ID_THREAD_RO, sizeof(struct thread_ro), tro)`
  и проверяет `tro->tro_owner == th`; `proc_get_ro()` так же проверяет `ZONE_ID_PROC_RO` и `ro->pr_proc == p`.
  → Подмена `thread->t_tro` (или `proc->p_proc_ro`) на RW-копию = panic при первом же syscall/проверке. Не делать.
- Структура `thread_ro` (0x70+ байт): `+0x00 tro_owner`, `+0x08 tro_cred`, `+0x10 tro_realcred`,
  `+0x18 tro_proc`, `+0x20 tro_proc_ro`, `+0x28 tro_task`, `+0x30 tro_exc_actions`.
- Оффсеты 24A446 (из профиля и кода): `proc.p_proc_ro=0x18`, `proc_ro.p_ucred=0x30`, `proc_ro.pr_task=0x08`,
  `ucred.cr_label=0x78`, `task.threads=0x50`, `thread.t_tro=0x410`, `thread.task_threads=0x400/0x408`,
  `thread.ctid=0x4e8`, `thread.options=0xc8`, `task.task_proc_ro=0x3c8`, `task.task_exc_guard=0x614`.
- Найдены мьютексы `proc` (раскладка `struct proc` по XNU + живое чтение, слово блокировки `0x220000xx`):
  - `p_mlock = proc+0x50`
  - `p_ucred_mlock = proc+0xc0`
  - `p_audit_mlock = proc+0xd0`
  Подтверждение: на нашем proc 24A446 прочитаны `proc+0x50 = 0x2200006a`,
  `proc+0xc0 = 0x2200006b`, `proc+0xd0 = 0x22000064` (три lck_mtx подряд по коду `proc_internal.h`).

## Тупики (не тратить время)

- `audittest`: `/ctl/audittest` вернул `getflagsRc=-1 getflagsErrno=78 (EINVAL)` и `setflagsRc=-1 errno=78`,
  `asid=0`, `ucred` не меняется. Процесс не в audit-сессии, `auditon` не создаёт новый cred.
- Подмена `thread->t_tro` на RW-копию: **нельзя**, будет panic.
  В XNU `get_thread_ro()` вызывает `zone_require_ro(ZONE_ID_THREAD_RO, ...)` и проверяет `tro_owner == th`;
  `kauth_cred_get()` и `current_cached_proc_cred_update()` на каждом syscall зовут `current_thread_ro()`
  (проверенную версию). Живая проверка PTE: `thread_ro`/`proc_ro`/`ucred`/`label`/`sandbox` — AP=2 (RO),
  RW-страницы (scratch, ext-узлы) — AP=0. `sandbox` тоже в RO-странице (AP=2).
  `terra`-копия в scratch не пройдёт `from_ro_map()`.
- `kauth_cred_proc_update` (`setuid`/`setgid`/`settid`) берёт `cur_cred` из `proc_ro->p_ucred`,
  а не из `thread_ro`; `settid` дополнительно требует `proc_suser` (root).

- Прямой kwrite в RO-зоны/код (в т.ч. в `thread_ro`/`proc_ro`/`ucred`/`mac_label`): panic.
- Подмена указателей `t_tro`/`p_proc_ro` на копию: panic из-за `zone_require_ro` и обратных ссылок.
- `mac_proc_enforce=0`, `mac_vnode_enforce=0`: не работают в релизе.
- `setuid`/`seteuid`/`setreuid`/`setgid`, `setgroups`, `setaudit_addr`, `setlogin`, `kern_settid`:
  не меняют cred или требуют прав (suser).
- `audit_session_join` с форжем порта: `ptrauth_auth_data` на `ip_kobject` требует PAC-подпись.
- Запись в proc_ro/thread_ro direct (до проверки) — паника; читать можно только заведомо
  валидные адреса: `/ctl/kread*` на невалидном VA валит ядро (проверено, был ребут).

## Текущий план: легальная подмена cred через `auditon(A_SETSFLAGS)`

Идея: заставить ядро самому поменять `proc_ro->p_ucred` на cred launchd путём подмены
стековой переменной `new_cred` в функции `kauth_cred_proc_update` в момент блокировки на `p->p_ucred_mlock`.

Шаги:
1. Добавить endpoint `/ctl/audittest`: вызвать `syscall(SYS_auditon, A_SETSFLAGS, &flags, sizeof(A_SETSFLAGS))`
   с `flags=0`; проверить, что вызов проходит (не блокируется sandbox/MACF), и что
   `ucred->cr_audit.as_aia_p` сменился на новую сессию (читать через `/ctl/kread64`).
   Это создаёт новый cred (uid 501) и новую audit-сессию, ставит блокировку в `audit_session_setaia`
   → `kauth_cred_proc_update`.
2. Реализовать RemoteCall-сценарий (по образцу `lara/kexploit/TaskRop/RemoteCall.m`):
   - поток A (dummy pthread) вызывает `auditon` и застревает на `lck_mtx_lock(&p_ucred_mlock)`;
   - арминг мьютекса (как в RemoteCall: lock word = ctid потока A);
   - main-поток сканирует kstack потока A, находит spilled `new_cred`
     (указатель на ucred с uid=501 и `cr_audit.as_aia_p` = новая сессия) и патчит его на cred launchd;
   - корректно отпустить мьютекс (release-механика из `lock_mtx.c`, `0x40000000` + вызов из main);
   - ядро само через `zalloc_ro_update_field_atomic` запишет launchd cred в `proc_ro->p_ucred`;
   - на входе в следующий syscall `current_cached_proc_cred_update()` обновит `tro_cred`/`tro_realcred`.
3. Проверить `getuid()==0`, затем `/ctl/exec` (`/bin/df`, неподписанный бинарь).
4. Далее `/var/jb` и Sileo.

## Что нужно обходить

- Sandbox (`process-fork`, `process-exec*`) — снимается только сменой cred/лейбла на launchd-подобный (через п.1–2) или RW-правкой sandbox-структуры (не проверено).
- SPTM/PPL: прямые записи в RO (zalloc RO зоны, page table, mac_label, ucred, thread_ro) запрещены; менять только через легальные kernel-пути (`zalloc_ro_update_field*`).
- PAC: указатели с ptrauth (например `ucred->cr_label`, `ip_kobject`) требуют подписи; использовать готовые указатели/значения из ядра.
- AMFI/код-сигнатура: `mac_proc_enforce` не помогает; после root проверить `cs_enforcement_disable`/AMFI-хуки или запуск через доверенный бинарь.
- KASLR: после ребута пересчитывать `kernelBase`/`kernelSlide` из `/status.json`, оффсеты из `research/profile-24A446.json`.

## Где что лежит (хост)

Всё в одной папке: `/home/cursed/Tsush1ma/`.

- `src/`, `Config/`, `project.yml`, `.github/` — исходники и сборка.
- `PROGRESS.md`, `README.md` — этот журнал и описание.
- `research/profile-24A446.json` — оффсеты; `research/ctl_client.py` — клиент к `/ctl/*`.
- `research/kernel/` — дампы ядра 24A446 (kernelcache*, sptm.*, txm.*, amfi.macho) и `sonnet_prompt.txt`.
  (файлы большие, в git не добавлять — см. `.gitignore`).
- `legacy/altworld/` — старая копия проекта (оригинал из GitHub), только для истории.
- `/tmp/opencode/xnu-main/` — исходники XNU (bsd, osfmk); `/tmp/kc/kernel.bin` — ядро для дизасма (временные).
- Прошлые заметки: `/tmp/opencode/prev_session_tail.txt`, `/home/cursed/.local/share/opencode/brain/episodic/`.

## Журнал изменений

- 2027-01-02: добавлен обход TXM/trustcache (первая попытка) — `src/kexploit/txm_tc.m` (`txm_tc_diag`), endpoint `/ctl/txm` (`?apply=1` для записи).
  - TXM runtime base берётся из `SPTMArgs -> *(SPTMArgs) + 0x60 (debug header) -> +0x20`.
  - `txm_trustcache_root` = TXM+0x1c400; ячейка головы списка = `*(root+0x20)` (на этом буте TXM+0x84c18, значение 0 — список пуст).
  - `txm_developer_mode_storage` = TXM+0x84db4 (значение 1, не пишем).
  - Тестовый бинарь: копия `/bin/df` с изменённым байтом в identifier CodeDirectory (страницы не меняются, cdhash новый, не в trust cache).
  - Фейковая нода trustcache (struct 0x28: next=0, type=5, fileptr=+0x28; файл v1 {version=1, uuid, length=1, entry{cdhash,hash_type,flags}}) пишется в zero-padding TXM RW страницы TXM+0x1c5b0 и вставляется в список (пустой список → пишем head storage).
  - В `/ctl/rcspawn` после `unspawn` добавлен `tcspawn` через launchd (rc_df_tc_test).
  - Синтаксис txm_tc.m и rctest.m проверен clang; Swift проверяется только в CI.

- 2027-01-01: добавлен `/ctl/rcspawn?cmd=...` — RemoteCall на `launchd` (uid 0, без sandbox),
  `posix_spawn("/bin/sh", "-c", cmd)`. Вывод команды пишется в `Documents/rcroot.txt` и возвращается в JSON.
  Код: `src/kexploit/rctest.m` (`lara_rclaunchd_spawn`), `src/LiveLogServer.swift` (`ctlRcSpawn`).
  Цель — проверить запуск `/bin/sh` из контекста launchd (обход sandbox и AMFI через системный бинарь).
- 2027-01-01: исправлен краш на старте после переустановки (новый контейнер → нет `Documents/kernelcache`).
  `resolvekernoffsets()` в `src/kexploit/offsets.m` теперь проверяет наличие файла до вызова XPF
  (раньше `emergencyfixfunctiontobereplacedlateronquestionmark()` звал XPF с несуществующим путём →
  SIGSEGV в `libxpf fat_init_from_memory_stream`). При отсутствии файла возвращает false, приложение стартует.

- 2026-12-31: проект скопирован в `Tsush1ma/`, переименованы отображаемое имя/таргет/схема/сборка/IPA
  (бандл ID сохранён), `AltWorldApp.swift` → `Tsush1maApp.swift`, entitlements → `Config/Tsush1ma.entitlements`.
  Добавлен этот журнал и папка `research/`.
- 2026-12-31: устройство — логи переименованы в `tsush1ma.log` / `tsush1ma-research.log`,
  при старте старые `lara.log` / `research.log` переименовываются автоматически.
  Подготовлен переход на новый репозиторий Project Tsush1ma.
