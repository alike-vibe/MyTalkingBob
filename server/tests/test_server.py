"""Tests for MyTalkingBob bridge server."""

from __future__ import annotations

import asyncio
from pathlib import Path

from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app
from app.models import BobVerdict
from app.runner import strip_ansi, summarize_for_bob


def make_test_app(tmp_path: Path, auth_token: str = "secret123"):
    settings = Settings(
        auth_token=auth_token,
        project_dir=tmp_path,
        agent_command_template="python3 -c \"import sys; print('Done:', sys.argv[1])\" {prompt}",
        stt_provider="preview_fallback",
        tts_provider="none",
        data_dir=tmp_path / "data",
    )
    return create_app(settings)


def test_strip_ansi_and_summarize():
    raw = "\x1b[32mГотово!\x1b[0m\r\n```python\nprint(1)\n```\r\nТесты прошли успешно."
    clean = strip_ansi(raw)
    assert "\x1b" not in clean
    assert "\r" not in clean

    verdict, speech = summarize_for_bob(raw, exit_code=0)
    assert verdict == BobVerdict.YES
    assert speech.startswith("Yes!")
    assert "Тесты прошли успешно" in speech

    err_verdict, err_speech = summarize_for_bob("fatal: boom", exit_code=1)
    assert err_verdict == BobVerdict.ERROR
    assert err_speech.startswith("No!")


def test_health_and_auth_guard(tmp_path: Path):
    app = make_test_app(tmp_path, auth_token="topsecret")
    with TestClient(app) as client:
        r = client.get("/health")
        assert r.status_code == 200
        assert r.json()["status"] == "ok"

        unauth = client.get("/api/tasks")
        assert unauth.status_code == 401

        auth = client.get("/api/tasks", headers={"Authorization": "Bearer topsecret"})
        assert auth.status_code == 200
        assert auth.json() == []


def test_text_task_pty_execution_and_poll(tmp_path: Path):
    app = make_test_app(tmp_path, auth_token="tok")
    headers = {"Authorization": "Bearer tok"}
    with TestClient(app) as client:
        resp = client.post(
            "/api/tasks/text",
            json={"prompt": "проверь проект"},
            headers=headers,
        )
        assert resp.status_code == 202
        task_id = resp.json()["id"]

        # Poll until call_event appears
        events = []
        since = 0
        for _ in range(20):
            poll_resp = client.get(
                f"/api/events/poll?since={since}&timeout=0.2",
                headers=headers,
            )
            assert poll_resp.status_code == 200
            body = poll_resp.json()
            since = body["latest_seq"]
            events.extend(body["events"])
            if any(ev["type"] == "call_event" and ev["task_id"] == task_id for ev in events):
                break

        call_events = [ev for ev in events if ev["type"] == "call_event" and ev["task_id"] == task_id]
        assert len(call_events) == 1
        payload = call_events[0]["payload"]
        assert payload["status"] == "completed"
        assert "проверь проект" in payload["tty_tail"]

        task_resp = client.get(f"/api/tasks/{task_id}", headers=headers)
        assert task_resp.status_code == 200
        assert task_resp.json()["exit_code"] == 0


def test_voice_upload_fallback_and_debug_call(tmp_path: Path):
    app = make_test_app(tmp_path, auth_token="")
    with TestClient(app) as client:
        # Multipart upload with preview_text fallback
        resp = client.post(
            "/api/tasks",
            files={"audio": ("cmd.m4a", b"FAKEAUDIO", "audio/m4a")},
            data={"preview_text": "добавь кнопку в проект", "device_id": "iphone6"},
        )
        assert resp.status_code == 202
        task_id = resp.json()["id"]

        # Also test debug call endpoint
        dbg = client.post("/api/debug/call", json={"generate_tts": False})
        assert dbg.status_code == 200
        dbg_id = dbg.json()["task_id"]

        # Wait briefly and verify both tasks exist
        import time

        for _ in range(20):
            t = client.get(f"/api/tasks/{task_id}").json()
            if t["status"] in ("completed", "failed"):
                break
            time.sleep(0.05)

        t = client.get(f"/api/tasks/{task_id}").json()
        assert t["status"] == "completed"
        assert "добавь кнопку в проект" in t["tty_output"]

        tasks_list = client.get("/api/tasks").json()
        ids = {item["id"] for item in tasks_list}
        assert task_id in ids
        assert dbg_id in ids
