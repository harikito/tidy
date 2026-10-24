"""Telegram control bot for Tidy.

Answers ONLY the chat in TELEGRAM_CHAT_ID. Runs a fixed set of commands (no shell, no user-supplied
arguments): digest via the `executive-manager` subagent, `swift test`, `Scripts/build.sh`, next-phase brief.
"""
from __future__ import annotations

import asyncio
import logging
import os
import re
import shutil
from pathlib import Path

from dotenv import load_dotenv
from telegram import InlineKeyboardButton, InlineKeyboardMarkup, Update
from telegram.ext import Application, CallbackQueryHandler, CommandHandler, ContextTypes, filters

HERE = Path(__file__).resolve().parent
PROJECT_ROOT = HERE.parent.parent
load_dotenv(HERE / ".env")

BOT_TOKEN = os.environ["BOT_TOKEN"]
ALLOWED_CHAT_ID = int(os.environ["TELEGRAM_CHAT_ID"])

TELEGRAM_LIMIT = 4000
TEST_TIMEOUT = 600
BUILD_TIMEOUT = 900
DIGEST_TIMEOUT = 900

logging.basicConfig(format="%(asctime)s %(levelname)s %(name)s: %(message)s", level=logging.INFO)
# httpx logs full request URLs, which contain the bot token.
logging.getLogger("httpx").setLevel(logging.WARNING)
log = logging.getLogger("tidy-bot")

# One heavy job at a time (a build and a test run would fight over .build and the CPU).
_job_lock = asyncio.Lock()

KEYBOARD = InlineKeyboardMarkup([
    [InlineKeyboardButton("📊 Дайджест", callback_data="digest")],
    [
        InlineKeyboardButton("🧪 Запустить тесты", callback_data="tests"),
        InlineKeyboardButton("🛠 Сборка", callback_data="build"),
    ],
    [InlineKeyboardButton("🚀 Следующая фаза", callback_data="next_phase")],
])

NEXT_PHASE_BRIEF = """🚀 Следующая фаза — v2.0: пути кеша Adobe / DaVinci Resolve / Final Cut Pro

Задача для разработчика (агента):
1. Read-only замер путей кеша (по образцу docs/research/capcut-paths.md и Scripts/measure-*):
   • Adobe Premiere Pro / After Effects: Media Cache Files, Media Cache, Disk Cache
   • DaVinci Resolve: CacheClip, ProxyMedia, Gallery stills
   • Final Cut Pro: Render Files, Transcoded/Proxy/Optimized Media, Analysis Files
2. Результат — отчёты в docs/research/, по одному на редактор: путь, размер, что внутри, можно ли чистить.
3. Путь, не подтверждённый замером, остаётся unknown и не очищается.

Жёсткие рамки:
• Файлы проектов (.prproj, .aep, .drp, .fcpbundle, база Resolve) не читать и не сканировать.
• Только чтение, никакого удаления.

Готов отдать задачу в работу — откройте сессию в Claude Code и скажите «начинай замеры»."""


def _trim(text: str, limit: int = TELEGRAM_LIMIT) -> str:
    text = text.strip() or "(пустой вывод)"
    return text if len(text) <= limit else "…" + text[-(limit - 1):]


async def _run(argv: list[str], timeout: int) -> tuple[int, str]:
    """Runs a fixed argv in the project root; returns (exit code, combined output)."""
    # The manual real-CapCut test must never run from the bot (rule 9, rule 6): drop its switch from the environment.
    env = {key: value for key, value in os.environ.items() if key != "RUN_REAL_CAPCUT_TESTS"}
    process = await asyncio.create_subprocess_exec(
        *argv, cwd=PROJECT_ROOT, env=env,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT,
        stdin=asyncio.subprocess.DEVNULL,
    )
    try:
        output, _ = await asyncio.wait_for(process.communicate(), timeout=timeout)
    except asyncio.TimeoutError:
        process.kill()
        await process.wait()
        return -1, f"Превышено время ожидания ({timeout} с), процесс остановлен."
    return process.returncode or 0, output.decode("utf-8", errors="replace")


def _is_allowed(update: Update) -> bool:
    chat = update.effective_chat
    return chat is not None and chat.id == ALLOWED_CHAT_ID


async def start(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    if not _is_allowed(update):
        return
    await update.effective_chat.send_message("Tidy — панель управления. Выберите действие:", reply_markup=KEYBOARD)


async def on_button(update: Update, context: ContextTypes.DEFAULT_TYPE) -> None:
    query = update.callback_query
    if not _is_allowed(update):
        return  # silent: strangers get no reply at all
    await query.answer()
    action = query.data
    chat = update.effective_chat

    if action == "next_phase":
        await chat.send_message(NEXT_PHASE_BRIEF, reply_markup=KEYBOARD)
        return

    handlers = {"digest": _digest, "tests": _tests, "build": _build}
    handler = handlers.get(action)
    if handler is None:
        return
    if _job_lock.locked():
        await chat.send_message("⏳ Уже выполняется другая задача, подождите.")
        return
    async with _job_lock:
        try:
            await handler(chat)
        except Exception:  # noqa: BLE001 - report instead of dying
            log.exception("job %s failed", action)
            await chat.send_message("❌ Внутренняя ошибка бота, подробности в логе.")
    await chat.send_message("Что дальше?", reply_markup=KEYBOARD)


async def _tests(chat) -> None:
    await chat.send_message("🧪 Запускаю swift test…")
    code, output = await _run(["swift", "test", "--package-path", "Packages/AppCore"], TEST_TIMEOUT)
    summary = re.findall(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?", output)
    if summary and code != -1:
        total, skipped, failed = summary[-1]
        failed_n = int(failed)
        passed = int(total) - failed_n - int(skipped or 0)
        icon = "✅" if code == 0 and failed_n == 0 else "🔴"
        text = f"{icon} Тесты: прошло {passed}, упало {failed_n}, пропущено {skipped or 0} (всего {total})"
        if code != 0 or failed_n:
            errors = [line for line in output.splitlines() if "error:" in line][:10]
            text += "\n\n" + _trim("\n".join(errors) or output[-1500:], 2500)
    else:
        text = "🔴 Тесты не завершились нормально:\n\n" + _trim(output, 3000)
    await chat.send_message(text)


async def _build(chat) -> None:
    await chat.send_message("🛠 Собираю Tidy.app (Scripts/build.sh)…")
    code, output = await _run(["Scripts/build.sh"], BUILD_TIMEOUT)
    if code == 0 and "BUILD SUCCEEDED" in output:
        built = next((line for line in output.splitlines() if line.startswith("Built:")), "Built")
        await chat.send_message(f"✅ Сборка успешна\n{built}")
    else:
        errors = [line for line in output.splitlines() if "error:" in line][:10]
        await chat.send_message("🔴 Сборка не удалась\n\n" + _trim("\n".join(errors) or output, 3000))


async def _digest(chat) -> None:
    claude = shutil.which("claude") or str(Path.home() / ".local/bin/claude")
    await chat.send_message("📊 Готовлю дайджест (агент executive-manager), это займёт 1–3 минуты…")
    prompt = (
        "Сформируй дайджест текущего состояния Tidy для CEO Рамазана в своём стандартном формате. "
        "Прочитай git status, git log, docs/ROADMAP.md и один раз запусти swift test --package-path Packages/AppCore. "
        "Ответь только готовым текстом для Telegram (без Markdown-таблиц и блоков кода), не больше 1500 символов. "
        "Ничего не меняй и не отправляй."
    )
    code, output = await _run([
        claude, "-p", prompt, "--agent", "executive-manager", "--output-format", "text",
        "--allowedTools", "Read", "Grep", "Glob",
        "Bash(git status:*)", "Bash(git log:*)", "Bash(git diff:*)", "Bash(swift test:*)",
    ], DIGEST_TIMEOUT)
    if code == 0 and output.strip():
        await chat.send_message(_trim(output))
    else:
        await chat.send_message("🔴 Не удалось получить дайджест:\n\n" + _trim(output, 2000))


def main() -> None:
    application = Application.builder().token(BOT_TOKEN).build()
    only_owner = filters.Chat(chat_id=ALLOWED_CHAT_ID)
    application.add_handler(CommandHandler(["start", "menu"], start, filters=only_owner))
    application.add_handler(CallbackQueryHandler(on_button))
    log.info("Tidy bot started; project root: %s", PROJECT_ROOT)
    application.run_polling(allowed_updates=["message", "callback_query"], drop_pending_updates=True)


if __name__ == "__main__":
    main()
