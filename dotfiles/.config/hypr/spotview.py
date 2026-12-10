#!/usr/bin/env python3
import base64
import fcntl
import html
import json
import os
import subprocess
import sys
import textwrap
import time
import urllib.error
import urllib.request

CONFIG_DIR = os.path.expanduser("~/.config/spotview")
CAPTURE_DIR = os.path.expanduser("~/.cache/spotview")
RUNTIME_DIR = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
STATE_FILE = os.path.join(RUNTIME_DIR, "spotview.json")
LOCK_FILE = os.path.join(RUNTIME_DIR, "spotview.lock")
WAYBAR_SIGNAL = 8
BAR_MAX_CHARS = 40

PROMPT = """Look at the screenshot and find the problem, task or question that \
is in focus (the most prominent one). Solve it.

Reply as JSON with two fields, in this order:
- "reasoning": a short explanation of the problem and how you solved it \
(a few sentences; longer only if the problem needs it).
- "answer": the shortest possible answer or resolution, nothing else. For \
example an option label for multiple choice ("b", "a, c"), yes/no or \
true/false, a number, a word, a short phrase, a command or a one-line fix.
If nothing on screen needs solving, set "answer" to "?"."""

SCHEMA = {
    "type": "object",
    "properties": {
        "reasoning": {"type": "string"},
        "answer": {"type": "string"},
    },
    "required": ["reasoning", "answer"],
    "additionalProperties": False,
}


def load_config():
    path = os.path.join(CONFIG_DIR, "env")
    if os.path.exists(path):
        with open(path) as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    key, value = line.split("=", 1)
                    key = key.removeprefix("export ").strip()
                    os.environ.setdefault(key, value.strip().strip("'\""))
    key_paths = [
        os.path.join(os.path.dirname(os.path.realpath(__file__)), "spotview.key"),
        os.path.join(CONFIG_DIR, "key"),
    ]
    for key_path in key_paths:
        if "OPENROUTER_API_KEY" not in os.environ and os.path.exists(key_path):
            with open(key_path) as f:
                os.environ["OPENROUTER_API_KEY"] = f.read().strip()


def show(text, tooltip="", css_class="answer", popup=None):
    state = {"text": text, "tooltip": tooltip, "class": css_class} if text else {"text": ""}
    if popup:
        state["popup"] = popup
    tmp = STATE_FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f)
    os.replace(tmp, STATE_FILE)
    subprocess.run(["pkill", f"-RTMIN+{WAYBAR_SIGNAL}", "-x", "waybar"], check=False)


def capture():
    monitors = json.loads(subprocess.check_output(["hyprctl", "monitors", "-j"]))
    output = next((m["name"] for m in monitors if m.get("focused")), None)
    os.makedirs(CAPTURE_DIR, exist_ok=True)
    path = os.path.join(CAPTURE_DIR, time.strftime("%Y%m%d-%H%M%S") + ".jpg")
    cmd = ["grim", "-t", "jpeg", "-q", "90"]
    if output:
        cmd += ["-o", output]
    subprocess.run(cmd + [path], check=True)
    old = sorted(f for f in os.listdir(CAPTURE_DIR) if f.endswith(".jpg"))[:-20]
    for name in old:
        os.remove(os.path.join(CAPTURE_DIR, name))
    return path


def ask(image_path):
    key = os.environ.get("OPENROUTER_API_KEY")
    if not key:
        raise RuntimeError("no API key: set OPENROUTER_API_KEY or write spotview.key")
    with open(image_path, "rb") as f:
        image_b64 = base64.b64encode(f.read()).decode()
    body = {
        "model": os.environ.get("SPOTVIEW_MODEL", "anthropic/claude-haiku-5.5"),
        "messages": [{
            "role": "user",
            "content": [
                {"type": "text", "text": PROMPT},
                {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{image_b64}"}},
            ],
        }],
        "temperature": 0,
        "response_format": {
            "type": "json_schema",
            "json_schema": {"name": "solution", "strict": True, "schema": SCHEMA},
        },
        "provider": {"zdr": True, "data_collection": "deny"},
    }
    req = urllib.request.Request(
        "https://openrouter.ai/api/v1/chat/completions",
        data=json.dumps(body).encode(),
        headers={
            "Authorization": f"Bearer {key}",
            "Content-Type": "application/json",
            "X-Title": "spotview",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = json.load(resp)
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"HTTP {e.code}: {e.read().decode(errors='replace')[:300]}") from e
    if "error" in data:
        raise RuntimeError(str(data["error"])[:300])
    return parse((data["choices"][0]["message"].get("content") or "").strip())


def parse(content):
    start, end = content.find("{"), content.rfind("}")
    try:
        result = json.loads(content[start:end + 1])
        return str(result.get("reasoning", "")).strip(), str(result.get("answer", "")).strip()
    except ValueError:
        return "", content


def main():
    lock = open(LOCK_FILE, "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return
    load_config()
    seconds = float(os.environ.get("SPOTVIEW_SECONDS", "8"))
    try:
        path = capture()
        show("…", "asking…", "pending")
        reasoning, answer = ask(path)
        answer = " ".join(answer.split()) or "?"
        short = answer if len(answer) <= BAR_MAX_CHARS else answer[:BAR_MAX_CHARS - 1] + "…"
        tooltip = f"<b>{html.escape(answer)}</b>"
        if reasoning:
            tooltip += "\n\n" + html.escape(textwrap.fill(reasoning, 70))
        show(html.escape(short), tooltip, popup=[answer, reasoning])
    except Exception as e:
        print(f"spotview: {e}", file=sys.stderr)
        show("err", html.escape(textwrap.fill(str(e), 70)), "error", popup=["spotview error", str(e)])
    lock.close()
    time.sleep(seconds)
    with open(LOCK_FILE, "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        if os.path.getmtime(STATE_FILE) <= time.time() - seconds + 0.5:
            show("")


def popup():
    try:
        with open(STATE_FILE) as f:
            title, body = json.load(f)["popup"]
    except (OSError, ValueError, KeyError):
        return
    subprocess.run([
        "notify-send", "-a", "spotview", "-t", "30000",
        "-h", "string:x-dunst-stack-tag:spotview",
        title, html.escape(body),
    ], check=False)


if __name__ == "__main__":
    popup() if sys.argv[1:] == ["--popup"] else main()
