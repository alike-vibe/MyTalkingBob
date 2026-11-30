# Привет, AI-агент (Antigravity) на Linux-сервере!

Это брифинг для тебя по проекту **MyTalkingBob**. Прочитай его целиком перед началом работы на сервере.

---

## 1. Общая картина системы

Пользователь использует **iPhone 6 (iOS 12.5.8, jailbreak)**, подключённый через точку доступа **Galaxy S20 FE** и VPN (**WireGuard / ZeroTier**), как голосовой хаб общения с тобой и проектами в VS Code / Antigravity на этом Linux-сервере.

Сценарий работы вдохновлён игрой *My Talking Ben*:
1. Пользователь зажимает кнопку **Home** на iPhone 6 → **Activator** открывает `talkingbob://listen`.
2. iPhone записывает голос (`AVAudioEngine` + превью `SFSpeechRecognizer` + VAD авто-стоп по тишине) и отправляет его на наш Python-мост (`server/`).
3. Мост транскрибирует команду (`Whisper` / `preview_fallback`), запускает агентный CLI внутри `PTY` в директории целевого проекта (`BOB_PROJECT_DIR`) и стримит TTY-лог обратно на iPhone.
4. По завершении задачи мост генерирует голосовой отчёт (`TTS`) и отправляет событие `call_event` по `WS /ws` (или `GET /api/events/poll`).
5. iPhone 6 поднимает **нативный входящий звонок CallKit** от `Bob (Antigravity)`, озвучивает итог в трубку/динамик и показывает полный TTY-лог на экране.

---

## 2. Структура серверной части (`server/`)

- `server/app/main.py` — FastAPI-приложение (`/health`, `/api/tasks`, `/api/tasks/text`, `/api/events/poll`, `/api/audio/{task_id}`, `/api/debug/call`, `WS /ws`).
- `server/app/config.py` — настройки через переменные окружения с префиксом `BOB_` и файл `.env` (шаблон в `server/.env.example`).
- `server/app/stt.py` — Whisper STT (`local_whisper` через `faster-whisper`, `openai_whisper`, или `preview_fallback`) + конвертация аудио через `ffmpeg`.
- `server/app/runner.py` — запуск агентного CLI в псевдотерминале (`pty.openpty()`), очистка ANSI (`strip_ansi`) и формирование голосовой сводки (`summarize_for_bob`).
- `server/app/tts.py` — синтез речи для CallKit (`edge_tts`, `piper`, `openai_tts`, `none`).
- `server/app/ws_manager.py` — `EventBus` (WebSocket + кольцевой буфер для HTTP Long-Poll).
- `server/tests/test_server.py` — тесты (`pytest`).
- `docs/SETUP.md` — общая инструкция по настройке Linux-сервера, WireGuard и iPhone 6.

---

## 3. Что тебе нужно сделать на этом Linux-сервере прямо сейчас

1. **Проверить окружение**:
   - Убедиться, что установлены `python3` (>= 3.10), `python3-venv` и `ffmpeg` (`sudo apt install -y ffmpeg` при необходимости).
   - Узнать IP этого сервера в VPN-интерфейсе (например, `wg0` -> `10.8.0.1`) и проверить, что порт `8765` доступен из VPN-подсети.
   - Определить рабочую директорию целевого проекта, которым нужно управлять (`BOB_PROJECT_DIR`), и доступный в системе CLI-агент (`agy`, `gemini`, `claude`, `codex` или кастомный wrapper-скрипт).

2. **Развернуть и настроить `server/`**:
   ```bash
   cd server
   python3 -m venv .venv
   source .venv/bin/activate
   pip install -e ".[dev]"
   # Если сервер тянет локальный Whisper (CPU/GPU):
   # pip install -e ".[whisper]"
   cp .env.example .env
   ```
   Отредактировать `server/.env`:
   - `BOB_HOST=0.0.0.0`
   - `BOB_PORT=8765`
   - `BOB_AUTH_TOKEN=<надёжный токен, который пользователь введёт в настройках iPhone>`
   - `BOB_PROJECT_DIR=<абсолютный путь к проекту>`
   - `BOB_AGENT_COMMAND_TEMPLATE=<команда запуска CLI-агента с {prompt}>`
   - `BOB_STT_PROVIDER=local_whisper` (или `openai_whisper` / `preview_fallback`, если без Whisper)
   - `BOB_TTS_PROVIDER=edge_tts` (или `piper` / `none`)

3. **Проверить работу сервера**:
   - Запустить тесты: `.venv/bin/pytest -v` (должны пройти 4/4 теста).
   - Поднять сервис (вручную через `uvicorn app.main:app --host 0.0.0.0 --port 8765` или через `systemd` unit из `docs/SETUP.md`).
   - Проверить `curl http://127.0.0.1:8765/health`.
   - Когда пользователь подключит iPhone 6 по VPN и укажет URL + токен в настройках приложения, можно протестировать входящий CallKit-звонок запросом:
     ```bash
     curl -X POST http://127.0.0.1:8765/api/debug/call \
       -H "Authorization: Bearer <BOB_AUTH_TOKEN>" \
       -H "Content-Type: application/json" \
       -d '{"generate_tts": true}'
     ```

---

## 4. Как тебе нужно отвечать, когда задачи прилетают от Боба (через PTY)

Функция `summarize_for_bob()` в `server/app/runner.py` формирует голосовой ответ для звонка CallKit так:
- вырезает блоки кода (`` ```...``` ``) и markdown-символы;
- берёт **последние 4 непустые строки** твоего вывода (до 300 символов);
- подбирает реакцию Боба (`Yes!`, `No.`, `Хо-хо-хо!`) и отправляет на TTS.

Поэтому при выполнении задач, запущенных через мост **MyTalkingBob**:
1. Все технические детали, команды и диффы выводи в основной части лога (они попадут в TTY-консоль на экране iPhone).
2. **В самом конце ответа** всегда пиши 1–2 коротких предложения на русском языке специально для озвучки в телефонную трубку — без markdown, путей к файлам и фрагментов кода. Например:
   > Готово! Я поправил авторизацию и прогнал все тесты, они прошли успешно.
3. При неразрешимой ошибке завершай процесс с ненулевым exit code и короткой понятной причиной в последней строке — тогда Боб ответит «No!» и озвучит суть проблемы.
