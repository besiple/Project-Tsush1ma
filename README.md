# AltWorld

Лёгкое диагностическое SwiftUI-приложение для iOS (`Yet Another World` / `AltWorld`), созданное для работы в паре с USB-мостом на Linux (`libimobiledevice`).

## Что внутри
- **Overview:** живые системные метрики (`uname`, `ProcessInfo`, `TASK_VM_INFO`, доступная память Jetsam через `os_proc_available_memory`).
- **Dyld:** список загруженных в процесс системных образов и фильтрованный экспорт в USB-журнал.
- **Sandbox:** безопасная самопроверка доступности стандартных путей песочницы.
- **USB Log:** поток структурированных `os.Logger` сообщений (`subsystem: dev.besiple.altworld`), который скрипт на Linux читает через `idevicesyslog`.

## Альфа-релизы и сборка `.ipa`
1. Каждый коммит в `main` автоматически собирает `AltWorld-unsigned.ipa` в GitHub Actions и обновляет rolling pre-release под тегом **`alpha`**.
2. Готовый `.ipa` всегда доступен в разделе **Releases → `alpha`** (и в артефактах Actions `AltWorld-unsigned-ipa`).
3. Подпиши и установи файл на iPhone через Feather или другой стандартный подписыватель.

## Приём логов на Linux
```bash
../ios27_diff/sync_iphone_logs.sh --live --filter AltWorld
# или вытянуть telemetry.json / dyld_images.txt / session.log из Documents/ через afcclient:
../ios27_diff/sync_iphone_logs.sh --docs
```

## Terminus (kernel read/write)

В приложение встроен [Terminus](https://github.com/Revealer-team/Terminus) (`Sources/Terminus`, шаблоны HWX в `TerminusResources`) — ANE exploit, дающий чтение/запись памяти ядра на iOS 27.0–27.2.1. Вкладка **Terminus** показывает exact-профиль для текущих `hw.machine`/`kern.osversion` и запускает `krw_init` + встроенный kernel I/O probe.

- Работают только точные пары device/build из `Sources/Terminus/krw/target_profile.m` (`iPad16,1/24B156`, `iPhone12,1/24B156`, `iPhone12,3/24B156`, `iPhone12,8/24B156`, `iPhone12,8/24A446`, `iPhone19,2/24A446`, `iPhone19,4/24A94425`, `iPhone19,4/24C65`). Неизвестные пары (например, iPhone 13 `iPhone14,5`/`24A446`) отклоняются до инициализации ANE.
- Сборка идёт с `ARCHS=arm64e`, слинкованы `-lcompression` и `-lz`.
- Первый запуск скачивает точный kernelcache через `libgrabkernel2`, резолвит KASLR по утёкшим страницам и только потом поднимает примитив. Нужен интернет; приложение держать открытым.
- Лог пишется в `Documents/terminus.log` и дублируется в USB-журнал (`idevicesyslog` / `--filter AltWorld`).
- Terminus распространяется под GPL-3.0 (текст и лицензии vendored-зависимостей лежат в `Sources/Terminus`).
