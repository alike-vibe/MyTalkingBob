"""FastAPI bridge server entrypoint for MyTalkingBob."""

from __future__ import annotations

import asyncio
import logging
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

from fastapi import (
    Depends,
    FastAPI,
    File,
    Form,
    Header,
    HTTPException,
    Query,
    UploadFile,
    WebSocket,
    WebSocketDisconnect,
    status,
)
from fastapi.responses import FileResponse

from .config import Settings
from .models import BobVerdict, DebugCallRequest, TaskRecord, TaskStatus, TextTaskRequest
from .runner import run_agent_in_pty, summarize_for_bob
from .stt import STTService
from .tts import TTSService
from .ws_manager import EventBus

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger("mytalkingbob")


class BridgeState:
    """In-memory task registry and shared services."""

    def __init__(self, settings: Settings) -> None:
        self.settings = settings
        self.settings.ensure_dirs()
        self.stt = STTService(settings)
        self.tts = TTSService(settings)
        self.bus = EventBus()
        self.tasks: dict[str, TaskRecord] = {}
        self.audio_files: dict[str, Path] = {}
        self.background_tasks: set[asyncio.Task] = set()


def create_app(settings: Optional[Settings] = None) -> FastAPI:
    cfg = settings or Settings()
    state = BridgeState(cfg)

    app = FastAPI(title="MyTalkingBob Bridge", version="0.1.0")
    app.state.bridge = state

    def verify_token(authorization: Optional[str] = Header(default=None)) -> None:
        if not state.settings.auth_token:
            return
        expected = f"Bearer {state.settings.auth_token}"
        if authorization != expected:
            raise HTTPException(
                status_code=status.HTTP_401_UNAUTHORIZED,
                detail="Invalid or missing Bearer token",
            )

    async def _process_task(task_id: str, audio_path: Optional[Path]) -> None:
        task = state.tasks[task_id]
        try:
            task.status = TaskStatus.TRANSCRIBING
            task.updated_at = datetime.now(timezone.utc)
            await state.bus.publish(
                "task_updated",
                task_id,
                {"status": task.status.value, "preview_text": task.preview_text},
            )

            transcript, provider = await state.stt.transcribe(audio_path, task.preview_text)
            task.transcript = transcript
            task.updated_at = datetime.now(timezone.utc)

            if not transcript:
                raise ValueError("Не удалось распознать речь (пустой транскрипт).")

            task.status = TaskStatus.RUNNING
            await state.bus.publish(
                "task_updated",
                task_id,
                {
                    "status": task.status.value,
                    "transcript": transcript,
                    "stt_provider": provider,
                },
            )

            tty_chunks: list[str] = []

            async def _on_chunk(chunk: str) -> None:
                tty_chunks.append(chunk)
                task.tty_output = "".join(tty_chunks)
                await state.bus.publish("task_progress", task_id, {"chunk": chunk})

            exit_code, full_output = await run_agent_in_pty(
                transcript,
                state.settings,
                on_chunk=_on_chunk,
            )
            task.exit_code = exit_code
            task.tty_output = full_output
            verdict, summary_speech = summarize_for_bob(full_output, exit_code)
            task.verdict = verdict
            task.summary_speech = summary_speech
            task.status = TaskStatus.COMPLETED if exit_code == 0 else TaskStatus.FAILED

            tts_path = await state.tts.synthesize(summary_speech, task_id)
            if tts_path and tts_path.exists():
                state.audio_files[task_id] = tts_path
                task.audio_url = f"/api/audio/{task_id}"

            task.updated_at = datetime.now(timezone.utc)
            await state.bus.publish(
                "call_event",
                task_id,
                {
                    "caller_name": "Bob (Antigravity)",
                    "status": task.status.value,
                    "transcript": task.transcript,
                    "verdict": task.verdict.value,
                    "summary_speech": task.summary_speech,
                    "audio_url": task.audio_url,
                    "tty_tail": task.tty_output[-2000:],
                    "exit_code": task.exit_code,
                },
            )
        except Exception as exc:
            logger.exception("Task %s failed", task_id)
            task.status = TaskStatus.FAILED
            task.error = str(exc)
            task.verdict = BobVerdict.ERROR
            task.summary_speech = f"No! Произошла ошибка: {exc}"[:300]
            task.updated_at = datetime.now(timezone.utc)
            await state.bus.publish(
                "call_event",
                task_id,
                {
                    "caller_name": "Bob (Antigravity)",
                    "status": task.status.value,
                    "transcript": task.transcript,
                    "verdict": task.verdict.value,
                    "summary_speech": task.summary_speech,
                    "audio_url": None,
                    "tty_tail": task.tty_output[-2000:] or str(exc),
                    "exit_code": task.exit_code,
                },
            )

    def _spawn_task(task: TaskRecord, audio_path: Optional[Path]) -> None:
        state.tasks[task.id] = task
        bg = asyncio.create_task(_process_task(task.id, audio_path))
        state.background_tasks.add(bg)
        bg.add_done_callback(state.background_tasks.discard)

    @app.get("/health")
    async def health() -> dict:
        return {
            "status": "ok",
            "service": "mytalkingbob-bridge",
            "latest_seq": state.bus.latest_seq,
            "project_dir": str(state.settings.project_dir),
        }

    @app.post("/api/tasks", status_code=status.HTTP_202_ACCEPTED, dependencies=[Depends(verify_token)])
    async def create_voice_task(
        audio: Optional[UploadFile] = File(default=None),
        preview_text: str = Form(default=""),
        device_id: str = Form(default="iphone6"),
    ) -> TaskRecord:
        task_id = uuid.uuid4().hex[:12]
        audio_path: Optional[Path] = None
        if audio is not None and audio.filename:
            suffix = Path(audio.filename).suffix or ".m4a"
            audio_path = state.settings.uploads_dir / f"{task_id}{suffix}"
            content = await audio.read()
            audio_path.write_bytes(content)

        if audio_path is None and not preview_text.strip():
            raise HTTPException(status_code=400, detail="Provide either audio file or preview_text")

        record = TaskRecord(id=task_id, device_id=device_id, preview_text=preview_text.strip())
        _spawn_task(record, audio_path)
        return record

    @app.post("/api/tasks/text", status_code=status.HTTP_202_ACCEPTED, dependencies=[Depends(verify_token)])
    async def create_text_task(body: TextTaskRequest) -> TaskRecord:
        task_id = uuid.uuid4().hex[:12]
        record = TaskRecord(
            id=task_id,
            device_id=body.device_id,
            preview_text=body.prompt.strip(),
            transcript=body.prompt.strip(),
        )
        _spawn_task(record, None)
        return record

    @app.get("/api/tasks", dependencies=[Depends(verify_token)])
    async def list_tasks(limit: int = Query(default=20, ge=1, le=100)) -> list[TaskRecord]:
        ordered = sorted(state.tasks.values(), key=lambda t: t.created_at, reverse=True)
        return ordered[:limit]

    @app.get("/api/tasks/{task_id}", dependencies=[Depends(verify_token)])
    async def get_task(task_id: str) -> TaskRecord:
        task = state.tasks.get(task_id)
        if not task:
            raise HTTPException(status_code=404, detail="Task not found")
        return task

    @app.get("/api/audio/{task_id}", dependencies=[Depends(verify_token)])
    async def get_audio(task_id: str):
        path = state.audio_files.get(task_id)
        if not path or not path.exists():
            raise HTTPException(status_code=404, detail="TTS audio not found")
        media_type = "audio/mpeg" if path.suffix.lower() == ".mp3" else "audio/wav"
        return FileResponse(path, media_type=media_type, filename=path.name)

    @app.get("/api/events/poll", dependencies=[Depends(verify_token)])
    async def poll_events(
        since: int = Query(default=0, ge=0),
        timeout: float = Query(default=25.0, ge=0.0, le=55.0),
    ) -> dict:
        events = await state.bus.poll(since=since, timeout_sec=timeout)
        return {
            "latest_seq": state.bus.latest_seq,
            "events": [ev.model_dump(mode="json") for ev in events],
        }

    @app.post("/api/debug/call", dependencies=[Depends(verify_token)])
    async def trigger_debug_call(body: DebugCallRequest) -> dict:
        task_id = f"dbg-{uuid.uuid4().hex[:8]}"
        audio_url: Optional[str] = None
        if body.generate_tts:
            tts_path = await state.tts.synthesize(body.summary_speech, task_id)
            if tts_path and tts_path.exists():
                state.audio_files[task_id] = tts_path
                audio_url = f"/api/audio/{task_id}"

        record = TaskRecord(
            id=task_id,
            status=TaskStatus.COMPLETED,
            preview_text="[debug call]",
            transcript="[debug call]",
            tty_output=body.tty_tail,
            summary_speech=body.summary_speech,
            verdict=body.verdict,
            audio_url=audio_url,
            exit_code=0,
        )
        state.tasks[task_id] = record
        envelope = await state.bus.publish(
            "call_event",
            task_id,
            {
                "caller_name": body.caller_name,
                "status": record.status.value,
                "transcript": record.transcript,
                "verdict": record.verdict.value,
                "summary_speech": record.summary_speech,
                "audio_url": audio_url,
                "tty_tail": body.tty_tail,
                "exit_code": 0,
            },
        )
        return {"task_id": task_id, "seq": envelope.seq, "audio_url": audio_url}

    @app.websocket("/ws")
    async def websocket_endpoint(
        websocket: WebSocket,
        token: Optional[str] = Query(default=None),
    ) -> None:
        if state.settings.auth_token:
            auth_header = websocket.headers.get("authorization")
            bearer_ok = auth_header == f"Bearer {state.settings.auth_token}"
            query_ok = token == state.settings.auth_token
            if not (bearer_ok or query_ok):
                await websocket.close(code=4401)
                return

        await state.bus.connect(websocket)
        try:
            await websocket.send_json({"type": "hello", "latest_seq": state.bus.latest_seq})
            while True:
                msg = await websocket.receive_text()
                if msg.strip().lower() == "ping":
                    await websocket.send_json({"type": "pong", "latest_seq": state.bus.latest_seq})
        except WebSocketDisconnect:
            state.bus.disconnect(websocket)
        except Exception:
            state.bus.disconnect(websocket)

    return app


app = create_app()
