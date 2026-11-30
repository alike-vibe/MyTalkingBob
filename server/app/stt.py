"""Hybrid Speech-to-Text service (Whisper + iPhone SFSpeechRecognizer preview fallback)."""

from __future__ import annotations

import asyncio
import logging
import shutil
import subprocess
from pathlib import Path
from typing import Optional

import httpx

from .config import Settings

logger = logging.getLogger("mytalkingbob.stt")


class STTService:
    """Transcribes uploaded voice commands using local/remote Whisper with preview fallback."""

    def __init__(self, settings: Settings) -> None:
        self.settings = settings
        self._local_model = None

    def _get_local_model(self):
        if self._local_model is None:
            from faster_whisper import WhisperModel  # type: ignore

            logger.info("Loading faster-whisper model=%s", self.settings.whisper_model)
            self._local_model = WhisperModel(
                self.settings.whisper_model,
                device="auto",
                compute_type="int8",
            )
        return self._local_model

    def _convert_to_wav_sync(self, src_path: Path) -> Path:
        if src_path.suffix.lower() == ".wav":
            return src_path
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            return src_path
        wav_path = src_path.with_suffix(".16k.wav")
        cmd = [
            ffmpeg,
            "-y",
            "-i",
            str(src_path),
            "-ar",
            "16000",
            "-ac",
            "1",
            "-c:a",
            "pcm_s16le",
            str(wav_path),
        ]
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
        if res.returncode == 0 and wav_path.exists():
            return wav_path
        logger.warning("ffmpeg conversion failed (%s), using original audio", res.returncode)
        return src_path

    def _transcribe_local_sync(self, audio_path: Path, preview_text: str) -> str:
        prepared = self._convert_to_wav_sync(audio_path)
        model = self._get_local_model()
        segments, _info = model.transcribe(
            str(prepared),
            language=self.settings.whisper_language or None,
            initial_prompt=preview_text or None,
            vad_filter=True,
        )
        text = " ".join(seg.text.strip() for seg in segments if seg.text.strip()).strip()
        return text

    async def _transcribe_openai(self, audio_path: Path, preview_text: str) -> str:
        if not self.settings.openai_api_key:
            raise RuntimeError("BOB_OPENAI_API_KEY is empty for openai_whisper")
        prepared = await asyncio.to_thread(self._convert_to_wav_sync, audio_path)
        url = f"{self.settings.openai_base_url.rstrip('/')}/audio/transcriptions"
        headers = {"Authorization": f"Bearer {self.settings.openai_api_key}"}
        data = {"model": "whisper-1"}
        if self.settings.whisper_language:
            data["language"] = self.settings.whisper_language
        if preview_text:
            data["prompt"] = preview_text
        async with httpx.AsyncClient(timeout=60.0) as client:
            with prepared.open("rb") as f:
                files = {"file": (prepared.name, f, "audio/wav")}
                resp = await client.post(url, headers=headers, data=data, files=files)
                resp.raise_for_status()
                body = resp.json()
                return (body.get("text") or "").strip()

    async def transcribe(self, audio_path: Optional[Path], preview_text: str) -> tuple[str, str]:
        """Return (final_transcript, provider_used)."""
        clean_preview = (preview_text or "").strip()
        if audio_path is None or not audio_path.exists() or self.settings.stt_provider == "preview_fallback":
            return clean_preview, "preview_fallback"

        try:
            if self.settings.stt_provider == "local_whisper":
                text = await asyncio.to_thread(self._transcribe_local_sync, audio_path, clean_preview)
                if text:
                    return text, "local_whisper"
            elif self.settings.stt_provider == "openai_whisper":
                text = await self._transcribe_openai(audio_path, clean_preview)
                if text:
                    return text, "openai_whisper"
        except Exception as exc:
            logger.warning("Whisper STT failed (%s); falling back to preview_text", exc)

        return clean_preview, "preview_fallback"
