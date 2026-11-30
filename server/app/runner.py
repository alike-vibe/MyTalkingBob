"""PTY Agent CLI runner and Bob summary formatter."""

from __future__ import annotations

import asyncio
import errno
import logging
import os
import pty
import re
import shlex
from typing import Awaitable, Callable, Optional

from .config import Settings
from .models import BobVerdict

logger = logging.getLogger("mytalkingbob.runner")

ANSI_ESCAPE_RE = re.compile(
    r"(?:\x1B[@-Z\\-_]|\x1B\[[0-?]*[ -/]*[@-~]|\x1B\][^\x07\x1B]*(?:\x07|\x1B\\))"
)
CODE_FENCE_RE = re.compile(r"```[\s\S]*?```")
MARKDOWN_SYNTAX_RE = re.compile(r"[`*_>#]+")


def strip_ansi(raw: str) -> str:
    """Remove ANSI/VT100 terminal escape codes and normalize line endings."""
    cleaned = ANSI_ESCAPE_RE.sub("", raw)
    cleaned = cleaned.replace("\r\n", "\n").replace("\r", "\n")
    return cleaned


def build_agent_argv(template: str, prompt: str) -> list[str]:
    """Safely substitute {prompt} into the configured CLI template."""
    quoted_prompt = shlex.quote(prompt)
    if "{prompt}" in template:
        cmd_str = template.replace("{prompt}", quoted_prompt)
    else:
        cmd_str = f"{template} {quoted_prompt}"
    return shlex.split(cmd_str)


def summarize_for_bob(tty_output: str, exit_code: int) -> tuple[BobVerdict, str]:
    """Produce a concise Talking-Ben-style spoken verdict and summary from TTY output."""
    cleaned = strip_ansi(tty_output).strip()
    if exit_code != 0:
        tail_lines = [ln.strip() for ln in cleaned.splitlines() if ln.strip()][-3:]
        reason = " ".join(tail_lines) if tail_lines else f"код возврата {exit_code}"
        speech = f"No! Задача завершилась с ошибкой: {reason}"
        return BobVerdict.ERROR, speech[:360]

    no_code = CODE_FENCE_RE.sub(" [код обновлён] ", cleaned)
    no_md = MARKDOWN_SYNTAX_RE.sub(" ", no_code)
    lines = [re.sub(r"\s+", " ", ln).strip() for ln in no_md.splitlines() if ln.strip()]

    if not lines:
        return BobVerdict.HOHOHO, "Хо-хо-хо! Я всё выполнил, но терминал ничего не вывел."

    # Prefer the last non-trivial lines as the agent's final summary
    selected = " ".join(lines[-4:])
    lower = selected.lower()
    if any(tok in lower for tok in ("no", "нет", "не удалось", "ошибка", "failed")):
        verdict = BobVerdict.NO
        prefix = "No."
    elif any(tok in lower for tok in ("yes", "да,", "готово", "успешно", "passed", "done")):
        verdict = BobVerdict.YES
        prefix = "Yes!"
    else:
        verdict = BobVerdict.HOHOHO
        prefix = "Хо-хо-хо!"

    if len(selected) > 300:
        selected = selected[:297].rstrip() + "..."
    return verdict, f"{prefix} {selected}"


async def run_agent_in_pty(
    prompt: str,
    settings: Settings,
    on_chunk: Optional[Callable[[str], Awaitable[None]]] = None,
) -> tuple[int, str]:
    """Execute the configured agent command inside a pseudo-terminal and stream clean output."""
    argv = build_agent_argv(settings.agent_command_template, prompt)
    cwd = str(settings.project_dir.expanduser())
    if not os.path.isdir(cwd):
        cwd = os.getcwd()

    master_fd, slave_fd = pty.openpty()
    os.set_blocking(master_fd, False)

    env = os.environ.copy()
    env.setdefault("TERM", "xterm-256color")
    env.setdefault("COLUMNS", "100")
    env.setdefault("LINES", "30")

    loop = asyncio.get_running_loop()
    read_queue: asyncio.Queue[Optional[bytes]] = asyncio.Queue()

    def _on_readable() -> None:
        try:
            data = os.read(master_fd, 4096)
            if not data:
                loop.remove_reader(master_fd)
                read_queue.put_nowait(None)
            else:
                read_queue.put_nowait(data)
        except OSError as exc:
            if exc.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
                return
            loop.remove_reader(master_fd)
            read_queue.put_nowait(None)

    proc: Optional[asyncio.subprocess.Process] = None
    chunks: list[str] = []

    try:
        proc = await asyncio.create_subprocess_exec(
            *argv,
            stdin=slave_fd,
            stdout=slave_fd,
            stderr=slave_fd,
            cwd=cwd,
            env=env,
            preexec_fn=os.setsid,
        )
    finally:
        os.close(slave_fd)

    loop.add_reader(master_fd, _on_readable)

    async def _drain_output() -> None:
        while True:
            item = await read_queue.get()
            if item is None:
                break
            text = strip_ansi(item.decode("utf-8", errors="replace"))
            if text:
                chunks.append(text)
                if on_chunk is not None:
                    await on_chunk(text)

    drain_task = asyncio.create_task(_drain_output())
    try:
        exit_code = await asyncio.wait_for(proc.wait(), timeout=settings.agent_timeout_sec)
        # Allow reader callback to flush trailing PTY bytes
        await asyncio.sleep(0.05)
    except asyncio.TimeoutError:
        logger.warning("Agent command timed out after %ss", settings.agent_timeout_sec)
        proc.kill()
        await proc.wait()
        exit_code = -1
        timeout_msg = f"\n[MyTalkingBob] Превышен таймаут ({settings.agent_timeout_sec}с).\n"
        chunks.append(timeout_msg)
        if on_chunk is not None:
            await on_chunk(timeout_msg)
    finally:
        try:
            loop.remove_reader(master_fd)
        except Exception:
            pass
        read_queue.put_nowait(None)
        await drain_task
        try:
            os.close(master_fd)
        except OSError:
            pass

    return exit_code, "".join(chunks)
