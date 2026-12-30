#!/usr/bin/env python3
"""Verify the MCP handshake, root SSH access and a bounded write/read/cleanup probe."""

import argparse
import json
import select
import shlex
import subprocess
import sys
import time
from pathlib import Path
from secrets import token_hex


def send(proc, message):
    proc.stdin.write(json.dumps(message, separators=(",", ":")) + "\n")
    proc.stdin.flush()


def command_from_approval_prompt(prompt):
    prefix, separator, command = prompt.partition("\n\n")
    if not separator or not prefix.startswith("Confirm "):
        return None
    return command


def answer_approval(proc, message, approved_commands):
    params = message.get("params") or {}
    prompt = params.get("message") or ""
    command = command_from_approval_prompt(prompt)
    if command not in approved_commands:
        send(proc, {
            "jsonrpc": "2.0",
            "id": message["id"],
            "result": {"action": "decline"},
        })
        raise RuntimeError(f"Onverwachte goedkeuringsvraag geweigerd: {prompt!r}")
    send(proc, {
        "jsonrpc": "2.0",
        "id": message["id"],
        "result": {"action": "accept", "content": {"confirm": True}},
    })


def receive(proc, request_id, timeout, approved_commands):
    deadline = time.monotonic() + timeout
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError(f"Geen antwoord op verzoek {request_id} binnen {timeout} seconden")
        ready, _, _ = select.select([proc.stdout], [], [], remaining)
        if not ready:
            raise TimeoutError(f"Geen antwoord op verzoek {request_id} binnen {timeout} seconden")
        line = proc.stdout.readline()
        if not line:
            stderr = proc.stderr.read() if proc.poll() is not None else ""
            raise RuntimeError(f"De MCP-server stopte onverwacht. {stderr}")
        message = json.loads(line)
        if message.get("id") == request_id and ("result" in message or "error" in message):
            return message
        method = message.get("method")
        if method == "elicitation/create" and "id" in message:
            answer_approval(proc, message, approved_commands)
            continue
        if method and "id" in message:
            send(proc, {
                "jsonrpc": "2.0",
                "id": message["id"],
                "error": {"code": -32601, "message": "Unsupported client method"},
            })


def result_of(message):
    if "error" in message:
        raise RuntimeError(f"MCP-fout: {message['error']}")
    if "result" not in message:
        raise RuntimeError(f"Onverwacht MCP-antwoord: {message}")
    return message["result"]


def call_tool(proc, request_id, name, arguments, timeout, approved_commands):
    command = arguments.get("command")
    if command:
        approved_commands.add(command)
    try:
        send(proc, {
            "jsonrpc": "2.0",
            "id": request_id,
            "method": "tools/call",
            "params": {"name": name, "arguments": arguments},
        })
        call = result_of(receive(proc, request_id, timeout, approved_commands))
    finally:
        if command:
            approved_commands.discard(command)
    if call.get("isError"):
        raise RuntimeError(f"{name} is geweigerd of mislukt: {call}")
    return call


def text_of(call):
    return "\n".join(
        part.get("text", "")
        for part in call.get("content", [])
        if part.get("type") == "text"
    ).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", default=str(Path.home() / ".config" / "ssh-mcp" / "config.toml"))
    parser.add_argument("--server", default="ssh-mcp", help="Commando dat de MCP-server start")
    parser.add_argument("--timeout", type=float, default=30.0)
    args = parser.parse_args()

    command = shlex.split(args.server) + [f"--config={Path(args.config).expanduser()}"]
    proc = subprocess.Popen(
        command,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1,
    )
    approved_commands = set()

    try:
        send(proc, {
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {
                "protocolVersion": "2025-06-18",
                "capabilities": {"elicitation": {}},
                "clientInfo": {"name": "ssh-mcp-pi-verify", "version": "2.0"},
            },
        })
        initialized = result_of(receive(proc, 1, args.timeout, approved_commands))
        print(f"OK: MCP initialize met {initialized.get('serverInfo', {}).get('name', 'onbekende server')}")

        send(proc, {"jsonrpc": "2.0", "method": "notifications/initialized"})
        send(proc, {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = result_of(receive(proc, 2, args.timeout, approved_commands)).get("tools", [])
        names = {tool.get("name") for tool in tools}
        missing = {"read-command", "run-command"} - names
        if missing:
            raise RuntimeError(f"Verplichte tools ontbreken in tools/list: {sorted(missing)}")
        print(f"OK: tools/list met {len(tools)} tools, inclusief read-command en run-command")

        root_call = call_tool(proc, 3, "read-command", {"command": "id -u"}, args.timeout, approved_commands)
        root_output = text_of(root_call)
        if root_output != "0":
            raise RuntimeError(f"SSH-doel is niet root: id -u gaf {root_output!r} in plaats van '0'")
        print("OK: read-command id -u via SSH gaf 0, dus het SSH-doel is root")

        token = token_hex(8)
        temporary_path = f"/tmp/ssh-mcp-verify-{token}.txt"
        write_command = (
            f"tmp={temporary_path}; trap 'rm -f \"$tmp\"' EXIT; "
            f"printf '%s' '{token}' > \"$tmp\" && cat \"$tmp\" && "
            "printf '\\nSSH_MCP_VERIFY_WRITE_OK\\n' && trap - EXIT && "
            "rm -f \"$tmp\" && printf '\\nSSH_MCP_VERIFY_CLEANUP_OK\\n'"
        )
        write_call = call_tool(proc, 4, "run-command", {"command": write_command}, args.timeout, approved_commands)
        write_output = text_of(write_call)
        if token not in write_output or "SSH_MCP_VERIFY_WRITE_OK" not in write_output:
            raise RuntimeError(f"De schrijf-/leesproef gaf niet de verwachte output: {write_output!r}")
        if "SSH_MCP_VERIFY_CLEANUP_OK" not in write_output:
            raise RuntimeError(f"De opruimproef is niet bevestigd: {write_output!r}")
        print("OK: run-command heeft een tijdelijk bestand geschreven, teruggelezen en opgeruimd")
        return 0
    except Exception as exc:
        print(f"FOUT: {exc}", file=sys.stderr)
        return 1
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=3)


if __name__ == "__main__":
    sys.exit(main())
