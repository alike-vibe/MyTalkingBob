# MyTalkingBob

Голосовой iOS-хаб на базе **iPhone 6 (iOS 12.5.8)** в стиле *My Talking Ben* для управления AI-агентом / IDE (Antigravity / VS Code CLI) на удалённом Linux-сервере.

## Состав проекта
- `ios/` — нативное приложение Swift 5 + UIKit для iOS 12.0+ (`arm64`):
  - запуск и авто-прослушивание по `talkingbob://listen` (через Activator по зажатию Home);
  - гибридный STT (`SFSpeechRecognizer` живое превью + запись WAV через `AVAudioEngine` с VAD-стопом по тишине);
  - входящий нативный звонок **CallKit** (`CXProvider`) с озвучкой ответа (TTS аудио с сервера или `AVSpeechSynthesizer` fallback);
  - встроенная TTY-консоль с живым выводом терминала с сервера.
- `server/` — Linux-сервер-мост на Python FastAPI:
  - приём голоса и Whisper STT (`faster-whisper` / OpenAI Whisper / preview fallback);
  - запуск агентного CLI в PTY с очисткой ANSI и стримингом прогресса;
  - генерация TTS-голоса Боба (`edge-tts` / `piper` / OpenAI TTS) и отправка `call_event` по WebSocket и HTTP Long-Poll.
- `scripts/build_ipa.sh` — сборка `Release` `.ipa` под `iOS 12.0` (`arm64`).
- `docs/SETUP.md` — подробная инструкция по настройке сервера, WireGuard, AppSync и Activator.
