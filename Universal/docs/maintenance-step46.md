# Telemt Universal — обслуживание шага 46

Установщик автоматически применяет следующие компоненты на Ubuntu 24.04:

- Fail2ban: jail `sshd`, backend `systemd`, `iptables-multiport`, фактический SSH-порт, `maxretry=5`, `findtime=10m`, `bantime=1h` с увеличением до 7 дней.
- Journald: `SystemMaxUse=200M`, `RuntimeMaxUse=50M`, `MaxRetentionSec=14day`.
- Rsyslog: отдельное правило останавливает дальнейшую обработку сообщений `telemt`, чтобы не дублировать их в файловых журналах.
- Logrotate: штатное правило `/etc/logrotate.d/rsyslog` управляется комплектом: daily, 7 поколений, `maxsize 50M`, compress и delaycompress.
- Unattended-upgrades: security-origin разрешён, автоматическая перезагрузка отключена. Telemt автоматически не обновляется; штатные Ubuntu origins не являются каналом обновления Telemt.

Для уже установленной системы:

```bash
cd /path/to/Universal
bash scripts/maintenance.sh --ssh-port 22 --install-packages
```

Команда не меняет UFW и SSH-конфигурацию. Она перезапускает только journald, rsyslog и Fail2ban, включает штатные apt timers и проверяет конфигурацию rsyslog/logrotate.

В конфигурации Telemt параметр находится в секции `[server]`:

```toml
max_connections = 1000
```

Это общий лимит активных соединений Telemt, включая сессии Middle Proxy. Для применения изменения требуется перезапуск Telemt. Проверка готовности установщика отдельно различает systemd-активность и наличие слушателя, HTTPS-маскировку и наличие включённого Middle Proxy; это не является функциональным испытанием Telegram.
