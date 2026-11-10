# AltWorld

Лёгкое диагностическое SwiftUI-приложение для iOS (`Yet Another World` / `AltWorld`), созданное для работы в паре с USB-мостом на Linux (`libimobiledevice`).

## Что внутри
- **Overview:** живые системные метрики (`uname`, `ProcessInfo`, `TASK_VM_INFO`, доступная память Jetsam через `os_proc_available_memory`).
- **Dyld:** список загруженных в процесс системных образов и фильтрованный экспорт в USB-журнал.
- **Sandbox:** безопасная самопроверка доступности стандартных путей песочницы.
- **USB Log:** поток структурированных `os.Logger` сообщений (`subsystem: dev.besiple.altworld`), который скрипт на Linux читает через `idevicesyslog`.

## Сборка `.ipa` через GitHub Actions
1. Запушь этот репозиторий на GitHub (`main`).
2. Открой вкладку **Actions** → workflow **Build Unsigned IPA** соберёт `AltWorld-unsigned.ipa` через `xcodegen` + `xcodebuild`.
3. Скачай артефакт `AltWorld-unsigned-ipa`, распакуй и подпиши/установи на iPhone через Feather или другой стандартный подписыватель.

## Приём логов на Linux
```bash
../ios27_diff/sync_iphone_logs.sh --live --filter dev.besiple.altworld
```
