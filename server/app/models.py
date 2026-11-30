"""Pydantic schemas for MyTalkingBob API and WebSocket/Long-Poll events."""

from datetime import datetime, timezone
from enum import Enum
from typing import Any, Optional

from pydantic import BaseModel, Field


class TaskStatus(str, Enum):
    QUEUED = "queued"
    TRANSCRIBING = "transcribing"
    RUNNING = "running"
    COMPLETED = "completed"
    FAILED = "failed"


class BobVerdict(str, Enum):
    YES = "yes"
    NO = "no"
    HOHOHO = "hohoho"
    ERROR = "error"


class TaskRecord(BaseModel):
    id: str
    created_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))
    updated_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))
    status: TaskStatus = TaskStatus.QUEUED
    device_id: str = "iphone6"
    preview_text: str = ""
    transcript: str = ""
    tty_output: str = ""
    summary_speech: str = ""
    verdict: BobVerdict = BobVerdict.HOHOHO
    audio_url: Optional[str] = None
    exit_code: Optional[int] = None
    error: Optional[str] = None


class TextTaskRequest(BaseModel):
    prompt: str = Field(..., min_length=1, max_length=8000)
    device_id: str = "iphone6"


class DebugCallRequest(BaseModel):
    caller_name: str = "Bob (Antigravity)"
    summary_speech: str = "Хо-хо-хо! Связь с сервером отличная. Я готов к работе в проекте!"
    verdict: BobVerdict = BobVerdict.HOHOHO
    tty_tail: str = "[debug] CallEvent test triggered on server."
    generate_tts: bool = True


class EventEnvelope(BaseModel):
    seq: int
    type: str
    task_id: str
    timestamp: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))
    payload: dict[str, Any] = Field(default_factory=dict)
