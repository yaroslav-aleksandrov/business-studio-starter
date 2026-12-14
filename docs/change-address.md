# Смена адреса Business Studio (RC2)

Для новой установки можно сразу указать готовое DNS-имя вместо IPv4 в обычной [инструкции](quick-start.md). Для уже установленной RC2 используется отдельный режим. Он поддерживает IP → домен, домен → домен и домен → публичный IPv4 того же VPS.

1. В панели DNS настройте одну A-запись нового домена на публичный IPv4 VPS. AAAA, если есть, должна указывать на этот же VPS. Cloudflare — DNS only. Не используйте имя действующего приложения. До конца перехода оставьте старую DNS-запись.
2. Завершите задачи ИИ, закройте Studio. Hub и Runner кратковременно перезапускаются. На компьютере запустите команду ниже; при запросе подключения укажите сохранённый IP либо прежний рабочий домен.

### Windows (PowerShell)

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $file = Join-Path $HOME 'business-studio-install.ps1'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://raw.githubusercontent.com/yaroslav-aleksandrov/business-studio-starter/release/rootless-installer-rc2/install-windows.ps1' -OutFile $file
    Unblock-File -LiteralPath $file
    powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $file -ChangeAddress
}
```

### macOS (Terminal)

```bash
curl -fL --proto '=https' --proto-redir '=https' 'https://raw.githubusercontent.com/yaroslav-aleksandrov/business-studio-starter/release/rootless-installer-rc2/install-macos.sh' -o "$HOME/business-studio-install.sh" &&
bash "$HOME/business-studio-install.sh" --change-address
```

3. Введите новый адрес, подтвердите смену после проверки. Старый маршрут сохраняется до получения доверенного сертификата нового адреса. Затем проверяются HAPI, новый вход и Runner; при успехе старый маршрут Studio удаляется. Пароль остаётся прежним. Войдите в новом браузерном origin заново (локальные настройки браузера могут не перенестись). Приложения из sites/*.caddy и их данные не меняются.

При обычной ошибке установщик пытается вернуть прежний Caddyfile, publicUrl, CORS и маркер. При частичном отказе выполняет оставшиеся операции восстановления, журнал не удаляет до успеха. При отключении SSH сессия сохраняется. При принудительной остановке VPS или незавершённом откате повторите ту же команду; сохранённый журнал сначала восстанавливает прежний адрес. Если прежний DNS уже удалён, откат конфигурации не восстановит DNS автоматически. Не удаляйте журнал вручную.

Режим предназначен только для стандартного Caddyfile RC2 и штатных настроек publicUrl/CORS. Нестандартные изменения и конфликт нового адреса с приложениями приводят к остановке. Для старых завершённых RC2 при явном запуске обслуживания допускается совместимый fast-forward кода установщика, не обновление компонентов платформы. RC1 автоматически не мигрируется.

**Статус:** кандидат, проверка полного перехода на реальном VPS с живыми сертификатами, HAPI, историей и отдельными приложениями обязательна. Не применять на ценной рабочей среде до приёмки.
