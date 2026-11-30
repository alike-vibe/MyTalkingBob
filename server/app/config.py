"""Configuration loader for MyTalkingBob bridge server."""

from pathlib import Path
from typing import Literal

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Runtime settings loaded from environment variables or .env."""

    model_config = SettingsConfigDict(
        env_prefix="BOB_",
        env_file=".env",
        env_file_encoding="utf-8",
        extra="ignore",
    )

    host: str = "0.0.0.0"
    port: int = 8765
    auth_token: str = ""

    project_dir: Path = Path(".")
    agent_command_template: str = "bash -lc \"echo 'MyTalkingBob echo:' {prompt}\""
    agent_timeout_sec: int = 600

    stt_provider: Literal["local_whisper", "openai_whisper", "preview_fallback"] = "local_whisper"
    whisper_model: str = "small"
    whisper_language: str = "ru"

    tts_provider: Literal["edge_tts", "piper", "openai_tts", "none"] = "edge_tts"
    tts_voice: str = "ru-RU-DmitryNeural"
    tts_rate: str = "+5%"
    tts_pitch: str = "-10Hz"

    openai_api_key: str = ""
    openai_base_url: str = "https://api.openai.com/v1"

    piper_bin: str = "piper"
    piper_model_path: str = ""

    data_dir: Path = Path("./data")

    @property
    def uploads_dir(self) -> Path:
        return self.data_dir / "uploads"

    @property
    def tts_dir(self) -> Path:
        return self.data_dir / "tts"

    def ensure_dirs(self) -> None:
        self.data_dir.mkdir(parents=True, exist_ok=True)
        self.uploads_dir.mkdir(parents=True, exist_ok=True)
        self.tts_dir.mkdir(parents=True, exist_ok=True)
