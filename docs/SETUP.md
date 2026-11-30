# MyTalkingBob — Инструкция по настройке и запуску

## 1. Настройка удалённого Linux-сервера (`server/`)

```bash
cd server
python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"
# Опционально для локального Whisper (если есть CPU/GPU на сервере):
pip install -e ".[whisper]"
```

Установите `ffmpeg` (для конвертации аудио с iPhone в 16kHz WAV):
```bash
sudo apt update && sudo apt install -y ffmpeg
```

Скопируйте `.env.example` в `.env` и настройте под свой проект и CLI-агент:
```bash
cp .env.example .env
```

Примеры `BOB_AGENT_COMMAND_TEMPLATE`:
- Claude Code CLI: `claude -p {prompt}`
- Gemini CLI: `gemini -p {prompt}`
- Codex CLI: `codex exec {prompt}`
- Antigravity / свой скрипт: `agy chat {prompt}` или `bash -lc "/opt/bob/run_ide_agent.sh {prompt}"`

Запуск сервера:
```bash
uvicorn app.main:app --host 0.0.0.0 --port 8765
```

### Пример `systemd`-сервиса (`/etc/systemd/system/mytalkingbob.service`)
```ini
[Unit]
Description=MyTalkingBob Bridge Server
After=network-online.target

[Service]
Type=simple
User=ubuntu
WorkingDirectory=/opt/MyTalkingBob/server
EnvironmentFile=/opt/MyTalkingBob/server/.env
ExecStart=/opt/MyTalkingBob/server/.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8765
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
```

---

## 2. Сеть VPN (iPhone 6 через Galaxy S20 FE Hotspot -> Linux-сервер)

1. На Linux-сервере поднимите WireGuard (`wg0`, например IP сервера `10.8.0.1`).
2. На iPhone 6 (iOS 12.5.8) установите официальный клиент **WireGuard** (из App Store -> Покупки / совместимая версия для iOS 12) или **OpenVPN**.
3. Добавьте профиль туннеля и включите WireGuard. Точка доступа Galaxy S20 FE может выдавать серый NAT, но внутри VPN iPhone 6 напрямую видит `http://10.8.0.1:8765`.

---

## 3. Настройка джейлбрейкнутого iPhone 6 (iOS 12.5.8)

### Сборка и установка
На MacBook Pro M5 Pro:
1. Для прямого запуска по кабелю: откройте `ios/MyTalkingBob.xcodeproj` в Xcode, выберите Team и нажмите **Run** на iPhone 6.
2. Для сборки `.ipa` без платной подписи (под **AppSync Unified**):
   ```bash
   chmod +x scripts/build_ipa.sh
   ./scripts/build_ipa.sh
   ```
   Установите `build/MyTalkingBob.ipa` через **Sideloadly**, **Filza** (с установленным `AppSync Unified`) или `ideviceinstaller`.

### Запуск по зажатию кнопки Home (Activator)
1. В Cydia/Sileo установите **Activator** (репозиторий `rpetri.ch/repo`).
2. Перейдите: `Activator -> Anywhere -> Home Button -> Long Hold`.
3. Назначьте действие: **Build -> Open URL** -> введите:
   ```
   talkingbob://listen
   ```
   (Если хотите отключить стандартную Siri на удержание Home: в Настройках iOS отключите Siri при удержании кнопки «Домой», либо в Activator выберите подавление стандартного действия).

### Фоновая работа CallKit при заблокированном экране
- В настройках приложения **MyTalkingBob** включён переключатель **«Фоновый Keep-Alive для iOS 12»**.
- Дополнительно на джейлбрейкнутом iOS 12 можно установить твик **Bakgrunnur** (или **BackgrounderAction**) и включить постоянный фон для `MyTalkingBob` + `WireGuard` — тогда входящий звонок CallKit прилетит мгновенно даже через часы простоя в кармане.
