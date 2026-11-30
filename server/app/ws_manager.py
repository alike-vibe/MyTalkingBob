"""WebSocket and HTTP Long-Poll event hub for delivering CallEvents to iOS 12."""

from __future__ import annotations

import asyncio
from collections import deque
from typing import Any

from fastapi import WebSocket

from .models import EventEnvelope


class EventBus:
    """Broadcasts task progress and CallEvents to WebSocket clients and Long-Poll buffers."""

    def __init__(self, max_history: int = 200) -> None:
        self._connections: set[WebSocket] = set()
        self._history: deque[EventEnvelope] = deque(maxlen=max_history)
        self._seq: int = 0
        self._condition = asyncio.Condition()

    @property
    def latest_seq(self) -> int:
        return self._seq

    async def connect(self, websocket: WebSocket) -> None:
        await websocket.accept()
        self._connections.add(websocket)

    def disconnect(self, websocket: WebSocket) -> None:
        self._connections.discard(websocket)

    async def publish(self, event_type: str, task_id: str, payload: dict[str, Any]) -> EventEnvelope:
        async with self._condition:
            self._seq += 1
            envelope = EventEnvelope(
                seq=self._seq,
                type=event_type,
                task_id=task_id,
                payload=payload,
            )
            self._history.append(envelope)
            self._condition.notify_all()

        if self._connections:
            serialized = envelope.model_dump(mode="json")
            stale: list[WebSocket] = []
            for ws in list(self._connections):
                try:
                    await ws.send_json(serialized)
                except Exception:
                    stale.append(ws)
            for ws in stale:
                self._connections.discard(ws)

        return envelope

    async def poll(self, since: int, timeout_sec: float = 25.0) -> list[EventEnvelope]:
        """Return events with seq > since, waiting up to timeout_sec if none are available yet."""
        async with self._condition:
            events = [ev for ev in self._history if ev.seq > since]
            if events or timeout_sec <= 0:
                return events
            try:
                await asyncio.wait_for(
                    self._condition.wait_for(lambda: any(ev.seq > since for ev in self._history)),
                    timeout=timeout_sec,
                )
            except asyncio.TimeoutError:
                return []
            return [ev for ev in self._history if ev.seq > since]
