# Business Studio Starter Kit — RC2

**Кандидат на контрольную установку, не готовый релиз.** Целевая архитектура: Ubuntu 24.04 LTS x86-64, HAPI, Codex CLI, GitHub, Rootless Docker / Compose и Caddy без root. Один участник — один VPS — единая доверенная среда. Coolify и CloudCLI не входят в установщик. Один секрет доступа к HAPI, без второго шлюзового пароля.

## Начало

**Новый участник:** [простая инструкция: 5 шагов, автоматическое подключение Windows/macOS](docs/quick-start.md). Начните с неё, если раньше не работали с VPS.

**Уже вошли в Studio?** [Первые 15 минут в Business Studio](docs/first-steps.md) — создайте первое приложение без навыков программирования.

Используйте только новый выделенный VPS с публичным IPv4, доступными TCP 22/80/443 и аварийной консолью. Пройдите [SSH-подготовку](docs/ssh-bootstrap.md). Установите Git при необходимости и загрузите кандидат:

```bash
cd /root
git clone --branch release/rootless-installer-rc2 --single-branch https://github.com/yaroslav-aleksandrov/business-studio-starter.git
cd business-studio-starter
git rev-parse HEAD
bash setup.sh --install
```

Зафиксируйте SHA. После предусмотренной установщиком перезагрузки подключитесь снова и повторите ту же команду. Установщик сохраняет этапы, не предназначен для обновления или миграции существующего VPS.

[Пошаговая инструкция](docs/install-guide.md) · [Архитектура](docs/architecture.md) · [Публикация приложений](docs/app-deployment.md) · [Статус и приёмка RC2](docs/release-rc2.md) · [Методология](docs/methodology.md) · [GitHub](docs/git-projects.md)

`bash setup.sh --status` — диагностика установленной среды. `bash setup.sh --help` — отдельные режимы. Не выполнять архивные сценарии CloudCLI, Coolify и миграции на чистой установке. Секреты вводятся владельцем локально и никогда не публикуются.

Системные обновления безопасности Ubuntu — штатные. Обновление версий платформы, восстановление на другом VPS пока не входят в RC2; они не должны ломать проекты и данные. См. статус приёмки. Смена адреса Studio — [отдельный режим обслуживания](docs/change-address.md), требует чистой приёмки.

[Реализация RC2 и критерии приёмки после первых пользовательских испытаний](docs/release-rc2.md).
