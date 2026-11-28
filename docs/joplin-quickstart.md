# Краткая инструкция для Joplin

1. Откройте Joplin и создайте отдельную записную книжку `Telemt Universal`.
2. Импортируйте нужные Markdown-файлы из `Projects/Telemt/docs/` и `Projects/Telemt/research/` через стандартный импорт Markdown.
3. Не импортируйте `.env`, TOML с рабочей конфигурацией, ключи, сертификаты, Backup и журналы.
4. Синхронизацию включайте только в собственном доверенном хранилище; секреты в заметки не копируйте.

Закрепите в отдельной доверенной заметке владельца фактический URL релиза
Universal и SHA-256 его tar.gz. SHA-256 обязателен: архив нельзя распаковывать
или запускать до успешной проверки.

Команда после публикации релиза (подставьте только значения из доверенной
заметки; URL не следует угадывать):

```bash
command -v curl >/dev/null || { echo 'curl is required' >&2; exit 1; }
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
cd "$tmp_dir"
URL='<RELEASE_ASSET_URL_FROM_TRUSTED_NOTE>'
SHA256='<RELEASE_ASSET_SHA256_FROM_TRUSTED_NOTE>'
curl --fail --location --proto '=https' --tlsv1.2 --output telemt-universal-1.0.0.tar.gz "$URL" && \
printf '%s  %s\n' "$SHA256" telemt-universal-1.0.0.tar.gz | sha256sum --check && \
tar -xzf telemt-universal-1.0.0.tar.gz && \
cd telemt-universal-1.0.0/Universal && \
bash scripts/setup.sh
```

`<RELEASE_ASSET_URL_FROM_TRUSTED_NOTE>` и `<RELEASE_ASSET_SHA256_FROM_TRUSTED_NOTE>`
обязательны и не должны заменяться догадкой. Не используйте `curl | bash`.
