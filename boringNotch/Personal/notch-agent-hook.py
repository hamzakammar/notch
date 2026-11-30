#!/usr/bin/env python3
"""Tell Notch what a coding agent is doing.

The hook reads the agent's JSON event on stdin and updates
~/Library/Application Support/Notch/agents.json. It also POSTs the same
record to 127.0.0.1:17341 so the notch updates immediately. Stdout stays
empty: Claude Code treats UserPromptSubmit stdout as extra prompt context.

Nothing is sent off the Mac. Shell command text is not stored, only the
tool name, so a command that contains a token does not land in the file.
"""

import argparse
import json
import os
import sys
import urllib.request
from datetime import datetime, timezone

MAX_CONTEXT = 16
SHELL_TOOLS = {"bash", "shell", "powershell"}


def support_dir(explicit):
    if explicit:
        return explicit
    return os.path.join(os.path.expanduser("~"), "Library", "Application Support", "Notch")


def shorten(value, limit=160):
    text = " ".join(str(value).split())
    if len(text) <= limit:
        return text
    return text[: limit - 1] + "…"


def basename(path):
    text = str(path).replace("\\", "/").rstrip("/")
    return text.split("/")[-1] or text


def first_line(value):
    text = str(value).strip().splitlines()
    return shorten(text[0] if text else "")


def context_from(payload):
    items = []
    tool = str(payload.get("tool_name") or "")
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    file_path = tool_input.get("file_path") or payload.get("file_path") or ""
    pattern = tool_input.get("pattern") or tool_input.get("query") or ""
    url = tool_input.get("url") or ""
    if file_path:
        items.append({"kind": "file", "label": shorten(file_path)})
    if pattern:
        items.append({"kind": "search", "label": shorten(pattern)})
    if url:
        items.append({"kind": "source", "label": shorten(url)})
    if tool:
        if tool.lower() in SHELL_TOOLS:
            items.append({"kind": "tool", "label": tool})
        elif file_path:
            items.append({"kind": "tool", "label": shorten(tool + " " + basename(file_path), 120)})
        elif pattern:
            items.append({"kind": "tool", "label": shorten(tool + " " + str(pattern), 120)})
        else:
            items.append({"kind": "tool", "label": tool})
    attachments = payload.get("attachments")
    if isinstance(attachments, list):
        for attachment in attachments:
            if isinstance(attachment, dict) and attachment.get("file_path"):
                items.append({"kind": "file", "label": shorten(attachment["file_path"])})
    return items


def summary_from(payload, state):
    if payload.get("prompt"):
        return first_line(payload["prompt"])
    if payload.get("message"):
        return first_line(payload["message"])
    if payload.get("title"):
        return first_line(payload["title"])
    tool = payload.get("tool_name")
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    file_path = tool_input.get("file_path") or payload.get("file_path") or ""
    if tool and file_path:
        return shorten(str(tool) + " " + basename(file_path), 120)
    if tool:
        return str(tool)
    if state == "waiting":
        return "Needs you"
    if state == "done":
        return "Finished"
    return "Working"


def agent_id(agent, payload):
    session = str(payload.get("session_id") or payload.get("conversation_id") or "")
    session = "".join(character for character in session if character.isalnum())[:12]
    if not session:
        return agent
    return agent + ":" + session


def load_agents(path):
    try:
        with open(path, encoding="utf-8") as handle:
            document = json.load(handle)
    except (OSError, ValueError):
        return []
    agents = document.get("agents") if isinstance(document, dict) else None
    return agents if isinstance(agents, list) else []


def save_agents(path, agents):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as handle:
        json.dump({"agents": agents}, handle, indent=2)
        handle.write("\n")
    os.replace(temporary, path)


def post_agent(record, port):
    body = json.dumps(record).encode("utf-8")
    request = urllib.request.Request(
        "http://127.0.0.1:%s/v1/agent" % port,
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=0.4) as response:
            response.read()
    except Exception:
        return


def upsert(agents, record):
    previous = next((agent for agent in agents if agent.get("id") == record["id"]), None)
    if previous:
        if not record["summary"]:
            record["summary"] = previous.get("summary") or ""
        old_context = previous.get("context") if isinstance(previous.get("context"), list) else []
        merged = old_context + record["context"]
        deduped = []
        for item in merged:
            if deduped and deduped[-1] == item:
                continue
            deduped.append(item)
        record["context"] = deduped[-MAX_CONTEXT:]
    else:
        record["context"] = record["context"][-MAX_CONTEXT:]
    agents = [agent for agent in agents if agent.get("id") != record["id"]]
    agents.append(record)
    agents.sort(key=lambda agent: agent.get("updatedAt") or "", reverse=True)
    return agents[:12]


def run(agent, name, state, support, port, payload):
    record = {
        "id": agent_id(agent, payload),
        "name": name,
        "state": state,
        "summary": summary_from(payload, state),
        "updatedAt": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "context": context_from(payload),
    }
    path = os.path.join(support, "agents.json")
    agents = upsert(load_agents(path), record)
    save_agents(path, agents)
    post_agent(record, port)


def self_test():
    import tempfile
    failures = []
    payload = {
        "session_id": "abc123",
        "tool_name": "Read",
        "tool_input": {"file_path": "/tmp/MixerView.swift"},
    }
    items = context_from(payload)
    if not any(item["kind"] == "file" and "MixerView.swift" in item["label"] for item in items):
        failures.append("file context")
    shell = context_from({"tool_name": "Bash", "tool_input": {"command": "echo secret-token"}})
    if any("secret-token" in item["label"] for item in shell):
        failures.append("shell command leaked")
    if not any(item["label"] == "Bash" for item in shell):
        failures.append("shell tool name")
    with tempfile.TemporaryDirectory() as directory:
        run("claude", "Claude Code", "working", directory, 1, payload)
        with open(os.path.join(directory, "agents.json"), encoding="utf-8") as handle:
            saved = json.load(handle)
        agent = saved["agents"][0]
        if agent["state"] != "working" or "MixerView.swift" not in agent["summary"]:
            failures.append("saved record " + json.dumps(agent))
        if not agent["id"].startswith("claude:"):
            failures.append("session id")
        run("claude", "Claude Code", "done", directory, 1, {"session_id": "abc123"})
        with open(os.path.join(directory, "agents.json"), encoding="utf-8") as handle:
            saved = json.load(handle)
        if saved["agents"][0]["state"] != "done":
            failures.append("state replace")
        if not saved["agents"][0]["context"]:
            failures.append("context dropped")
    if failures:
        print("FAILED", file=sys.stderr)
        for message in failures:
            print(" - " + message, file=sys.stderr)
        return 1
    print("ok", file=sys.stderr)
    return 0


def main():
    parser = argparse.ArgumentParser(description="Report one agent status to Notch")
    parser.add_argument("--agent", default="agent")
    parser.add_argument("--name", default="Agent")
    parser.add_argument("--state", default="working", choices=("working", "waiting", "done"))
    parser.add_argument("--support", default="")
    parser.add_argument("--port", type=int, default=17341)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        sys.exit(self_test())
    raw = sys.stdin.read()
    payload = {}
    if raw.strip():
        try:
            parsed = json.loads(raw)
            if isinstance(parsed, dict):
                payload = parsed
        except ValueError:
            payload = {}
    run(args.agent, args.name, args.state, support_dir(args.support), args.port, payload)


if __name__ == "__main__":
    main()
