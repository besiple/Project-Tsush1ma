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
