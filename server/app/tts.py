"""Text-to-Speech synthesizer for Bob's CallKit voice responses."""

from __future__ import annotations

import asyncio
import logging
import subprocess
from pathlib import Path
from typing import Optional

import httpx

from .config import Settings

logger = logging.getLogger("mytalkingbob.tts")


class TTSService:
    """Generates audio files for CallKit playback with automatic graceful fallback."""

    def __init__(self, settings: Settings) -> None:
        self.settings = settings

    async def synthesize(self, text: str, task_id: str) -> Optional[Path]:
        """Generate an audio file for `text`. Returns None if TTS is disabled or fails."""
        clean_text = (text or "").strip()
        if not clean_text or self.settings.tts_provider == "none":
            return None

        self.settings.ensure_dirs()
        try:
            if self.settings.tts_provider == "edge_tts":
                return await self._synth_edge(clean_text, task_id)
            if self.settings.tts_provider == "piper":
                return await asyncio.to_thread(self._synth_piper_sync, clean_text, task_id)
            if self.settings.tts_provider == "openai_tts":
                return await self._synth_openai(clean_text, task_id)
        except Exception as exc:
            logger.warning("TTS synthesis failed (%s); iPhone will use AVSpeechSynthesizer", exc)
        return None

    async def _synth_edge(self, text: str, task_id: str) -> Path:
        import edge_tts  # type: ignore

        out_path = self.settings.tts_dir / f"{task_id}.mp3"
        communicate = edge_tts.Communicate(
            text=text,
            voice=self.settings.tts_voice,
            rate=self.settings.tts_rate,
            pitch=self.settings.tts_pitch,
        )
        await communicate.save(str(out_path))
        return out_path

    def _synth_piper_sync(self, text: str, task_id: str) -> Path:
        if not self.settings.piper_model_path:
            raise RuntimeError("BOB_PIPER_MODEL_PATH is not configured")
        out_path = self.settings.tts_dir / f"{task_id}.wav"
        cmd = [
            self.settings.piper_bin,
            "--model",
            self.settings.piper_model_path,
            "--output_file",
            str(out_path),
        ]
        res = subprocess.run(
            cmd,
            input=text.encode("utf-8"),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=False,
        )
        if res.returncode != 0 or not out_path.exists():
            raise RuntimeError(f"piper exited with {res.returncode}: {res.stderr.decode(errors='ignore')}")
        return out_path

    async def _synth_openai(self, text: str, task_id: str) -> Path:
        if not self.settings.openai_api_key:
            raise RuntimeError("BOB_OPENAI_API_KEY is empty for openai_tts")
        out_path = self.settings.tts_dir / f"{task_id}.mp3"
        url = f"{self.settings.openai_base_url.rstrip('/')}/audio/speech"
        headers = {"Authorization": f"Bearer {self.settings.openai_api_key}"}
        payload = {
            "model": "gpt-4o-mini-tts",
            "voice": "onyx",
            "input": text,
            "response_format": "mp3",
        }
        async with httpx.AsyncClient(timeout=45.0) as client:
            resp = await client.post(url, headers=headers, json=payload)
            resp.raise_for_status()
            out_path.write_bytes(resp.content)
        return out_path
