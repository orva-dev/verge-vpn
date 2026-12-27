# Свой личный сервер Verge за 3 минуты (Self-Hosting Guide)

[English version (`SELF_HOSTING.md`)](SELF_HOSTING.md)

Verge работает по принципу **«твой сервер - твои ключи - ноль посредников»**. Поднять свой собственный шифрованный сервер с маскировкой под TLS 1.3 и подключиться с Mac можно за 3 минуты без Xcode и без ручной компиляции клиента.

---

## Что понадобится

1. **Любой VPS на Ubuntu 22.04 или 24.04 LTS** (1 vCPU, 512 МБ RAM - хватит с огромным запасом, обычно \$3–5/мес в США, Нидерландах, Германии или Финляндии).
2. **Открытый порт `TCP 443`** в фаерволе провайдера (в большинстве VPS он уже открыт).
3. **Готовое приложение Verge для macOS** из раздела [Releases](https://github.com/orva-dev/verge-vpn/releases) (`Verge-v1.4.0-macOS-arm64.dmg`).

---

## Шаг 1. Установка Verge на VPS (1 команда)

Подключитесь к вашему серверу по SSH (`ssh root@YOUR_SERVER_IP`) и выполните:

```bash
git clone --branch v1.4.0 https://github.com/orva-dev/verge-vpn.git
cd verge-vpn
sudo ./server/deploy.sh
```

Что сделает `deploy.sh` автоматически:
- Установит компилятор (если нужно) и соберёт `kestrel-proxy` на чистом C99 (`-O3 -flto`).
- Сгенерирует уникальную криптопару X25519 и 256-битный `PSK` в `/etc/kestrel/server.env` (`chmod 600`).
- Разложит списки блокировки рекламы и маршрутизации в `/etc/kestrel/`.
- Включит TCP BBR для высокой скорости при потерях пакетов и запустит `kestrel-proxy.service`.
- Выведет в консоль готовую **однострочную ссылку доступа `verge://...`** (и сохранит её в `/etc/kestrel/client-link.txt`).

Скопируйте строку, которая начинается с `verge://...`.

---

## Шаг 2. Подключение на Mac (без Xcode и компиляции)

1. Скачайте **`Verge-v1.4.0-macOS-arm64.dmg`** со страницы [GitHub Releases](https://github.com/orva-dev/verge-vpn/releases).
2. Откройте `.dmg` и перетащите **Verge** в папку **Applications**.
3. Первый запуск (сборка Open Source без платной подписи Apple Developer ID):
   ```bash
   xattr -cr /Applications/Verge.app
   ```
   *(либо Правый клик по `Verge.app` -> «Открыть»).*
4. На экране приветствия вставьте скопированную ссылку **`verge://...`** и нажмите **«Активировать ключ»**.
5. Нажмите **«Подключить»** - готово! Конфиг сохраняется локально в `~/Library/Application Support/Verge/live_config.json` с правами `600`.

> Чтобы позже поменять сервер, откройте **Настройки -> Сменить ключ** и вставьте новую ссылку `verge://...`.

---

## Шаг 3 (рекомендуется). Настройка настоящего Decoy-сайта на порту `8443`

Чтобы сервер был полностью неотличим от обычного HTTPS-сайта при активном пробинге, поднимите на этом же VPS любой статический сайт в Nginx на `127.0.0.1:8443`:

```bash
sudo apt install -y nginx certbot
```

1. Получите бесплатный TLS-сертификат Let's Encrypt на ваш домен (`certbot certonly --standalone -d example.com`).
2. Скопируйте шаблон [`server/nginx-stream-sni.conf.example`](../server/nginx-stream-sni.conf.example) в `/etc/nginx/sites-available/verge-decoy`, подставьте ваш домен и пути к сертификатам, включите сайт и перезапустите Nginx:
   ```bash
   sudo ln -s /etc/nginx/sites-available/verge-decoy /etc/nginx/sites-enabled/
   sudo nginx -t && sudo systemctl reload nginx
   ```
3. Проверьте из браузера `https://YOUR_SERVER_IP` - откроется настоящий сайт, а трафик Verge продолжит проходить по тому же порту 443.

---

## Шаг 4 (опционально). Резидентский SOCKS5 поверх Verge для ИИ

Если на вашем VPS ИИ-сервисы (Claude, ChatGPT, Gemini, Antigravity) просят капчу или ограничивают датацентровые IP, подключите чистый резидентский US ISP SOCKS5:

- **На клиенте (проще всего):** откройте в Verge вкладку **Функции -> Свой прокси поверх VPN -> Настроить**, вставьте строку `socks5://user:pass@ip:port`, выберите режим **«Только ИИ и сервисы»** и нажмите «Проверить прокси».
- **Или прямо на сервере:** отредактируйте `/etc/kestrel/routes.conf` (по образцу [`server/routes.conf.example`](../server/routes.conf.example)) и выполните `sudo systemctl restart kestrel-proxy`.

---

## Формат ссылки `verge://`

Ссылка `verge://<base64url>` кодирует компактный JSON без лишних полей:

```json
{
  "psk": "<64-hex>",
  "srv_pub": "<64-hex>",
  "cli_priv": "<64-hex>",
  "server_ip": "203.0.113.10",
  "server_port": 443,
  "sni": "dl.google.com",
  "country_ru": "Нидерланды",
  "country_en": "Netherlands",
  "city_ru": "Амстердам",
  "city_en": "Amsterdam"
}
```

> **Безопасность:** храните ссылку `verge://...` как приватный ключ - любой, у кого она есть, сможет подключаться к вашему серверу. Никогда не публикуйте её в открытом доступе.
