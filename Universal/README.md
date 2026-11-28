# Telemt Universal

Актуальная инструкция шага 40 находится в docs/install-guide-step40.md. Запуск выполняется явно через bash; используйте install.sh, diagnose.sh и show-links.sh из каталога scripts.

Активная часть комплекта: Bash-установщик для Ubuntu 24.04 LTS x86-64, проверенный бинарник Telemt 3.5.17, preflight, диагностика и документация.

Сценарий запуска описан в [docs/install-guide.md](docs/install-guide.md). Сначала выполняется `--dry-run`, затем установка только с явным `--yes`.

Обслуживание и безопасное применение настроек журналов, Fail2ban и обновлений описаны в [docs/maintenance-step46.md](docs/maintenance-step46.md). Для уже установленного тестового VPS используется `scripts/maintenance.sh`; рабочий VPS этим этапом не затрагивается.

Финальные проверки после перезагрузки и ограничения диагностики Middle Proxy описаны в [docs/maintenance-step47.md](docs/maintenance-step47.md).
# Telemt Universal

Активная часть комплекта — Bash-установщик для Ubuntu 24.04 LTS x86-64, проверенный Telemt 3.5.17, диагностика и локальные тесты. Запускайте скрипты явно через `bash`, что не зависит от executable bit после распаковки ZIP.

Установка описана в [install-guide.md](docs/install-guide.md), обслуживание — в [maintenance-step46.md](docs/maintenance-step46.md), управление пользователями и безопасные проверки обновлений — в [manage-step48.md](docs/manage-step48.md).

После установки используйте `sudo bash scripts/manage.sh menu`. Ссылки подключения выводятся только явной командой владельца; диагностика и журналы секреты не печатают. Функциональная проверка Telegram выполняется владельцем отдельно.
