# Telemt Universal — финальная проверка обслуживания

`maintenance.sh` сначала проверяет конфигурации `rsyslog` и `logrotate`, затем перезапускает journald, rsyslog и Fail2ban. `enable --now` используется только для включения timer units; уже работающие службы перечитывают настройки через явный restart.

Фактические параметры Fail2ban проверяются через `fail2ban-client`: maxretry 5, findtime 600 секунд, bantime 3600 секунд, increment `True`, maxtime 604800 секунд. Дополнительно проверяется эффективная apt-конфигурация: security origin присутствует, unattended-upgrades включён, `Automatic-Reboot=false`.

Диагностика различает:

- активность systemd и наличие TCP-listener;
- локальную HTTPS-маскировку на 8443;
- публичный HTTPS на 443 с проверкой CA/SNI через curl;
- включённую настройку Middle Proxy;
- маркеры Direct-DC fallback;
- маркер готовности ME pool, если он доступен без административного API.

При отключённом API отсутствие pool-маркера не объявляется неисправностью и не заменяется функциональным тестом Telegram. Startup Direct-DC fallback может быть штатным временным состоянием Telemt 3.5.17; изменение конфигурации по одному этому маркеру не выполняется.

После системного обновления владелец должен отдельно планировать перезагрузку и проверить `reboot-required`, failed units, SSH/UFW, службы, сертификат и `certbot renew --dry-run`.
