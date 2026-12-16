# Туннель WatchGPT для ReDNS

Служба работает рядом с ReDNS. Она принимает TLS на 8443/TCP и открывает соединения
только с локальным ReDNS на 127.0.0.1:443. Проверьте, что этот адрес обслуживает DoH
и SNI-прокси, а в списке ReDNS есть chatgpt.com и openai.com.

Сборка 6 использует POST через HTTPS, поскольку watchOS может игнорировать параметры
прокси URLSession. На `/v1/open` сервер проверяет ключ, целевой домен и SNI исходного
TLS ClientHello. Каждое продолжение `/v1/step` требует тот же ключ и одноразовый
идентификатор с временем жизни 20 секунд. Запрос `/v1/send` передаёт зашифрованные
записи TLS и возвращает поток от OpenAI. Запросы к трём доменам идут только через
локальный ReDNS. Также поддержан HTTPS CONNECT для ранних сборок. Оба варианта
используют один и тот же список доменов, секрет и ограничение 24 соединения.

- Домен в `REDNS_HOST` должен совпадать с `AppNetwork.gateway` и адресом в `WatchTLS.relayRequest`.
- Для входа используется имя `watch` и ключ отдельного устройства ReDNS через TLS.
  На сервере в `/etc/watchconnect/watch.sha256` хранится SHA-256 ключа без перевода строки
  в виде 64 шестнадцатеричных цифр. Вычисляйте хеш от последней части URL без слеша.
- Служба проверяет хеш, запрашивает ReDNS с ключом и сверяет SNI с разрешённым доменом.
  Отключение устройства в ReDNS запрещает новые туннели. Для полной смены ключа замените
  файл хеша и заново импортируйте адрес на часы.
- Служба получает сертификат с приватным ключом в едином PEM через systemd LoadCredential.
  Включите watchconnect.path для перезапуска при обновлении файла сертификата или хеша.
  Журнал содержит время и имя домена. Ключи и содержимое запросов не записываются.

## Установка на сервер ReDNS с systemd

Соберите под архитектуру сервера с Go 1.24 или новее в этом каталоге.

```sh
go test ./...
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o /tmp/watchconnect .
```

Перенесите бинарник, файл хеша с правами 600 и три файла systemd на сервер.
Проверьте пути сертификата и хеша в unit-файлах. На сервере выполните из каталога загрузки

```sh
install -m 755 watchconnect /usr/local/bin/watchconnect
install -d -m 700 /etc/watchconnect
install -m 600 watch.sha256 /etc/watchconnect/
install -m 644 watchconnect.service watchconnect.path watchconnect-refresh.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now watchconnect.service watchconnect.path
```

Перед открытием порта проверьте, что CONNECT к auth.openai.com:443 без ключа возвращает 407.
Для отключения остановите watchconnect.path и watchconnect.service, отключите их автозапуск
и удалите только правило 8443/TCP этой службы. Основной процесс ReDNS продолжит работать.
