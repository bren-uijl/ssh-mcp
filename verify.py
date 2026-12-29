#!/usr/bin/env python3
"""Verify the MCP handshake, tool discovery and one read-only SSH command."""

import argparse
import json
import select
import shlex
import subprocess
import sys
import time
from pathlib import Path


def send(proc, message):
    proc.stdin.write(json.dumps(message, separators=(",", ":")) + "\n")
    proc.stdin.flush()


def receive(proc, request_id, timeout):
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
            stderr = proc.stderr.read()
            raise RuntimeError(f"De MCP-server stopte onverwacht. {stderr}")
        message = json.loads(line)
        if message.get("id") == request_id:
            return message


def result_of(message):
    if "error" in message:
        raise RuntimeError(f"MCP-fout: {message['error']}")
    if "result" not in message:
        raise RuntimeError(f"Onverwacht MCP-antwoord: {message}")
    return message["result"]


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

    try:
        send(proc, {
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": {
                "protocolVersion": "2025-06-18",
                "capabilities": {},
                "clientInfo": {"name": "ssh-mcp-pi-verify", "version": "1.0"},
            },
        })
        initialized = result_of(receive(proc, 1, args.timeout))
        print(f"OK: MCP initialize met {initialized.get('serverInfo', {}).get('name', 'onbekende server')}")

        send(proc, {"jsonrpc": "2.0", "method": "notifications/initialized"})
        send(proc, {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
        tools = result_of(receive(proc, 2, args.timeout)).get("tools", [])
        names = {tool.get("name") for tool in tools}
        if "read-command" not in names:
            raise RuntimeError("read-command ontbreekt in tools/list")
        print(f"OK: tools/list met {len(tools)} tools, inclusief read-command")

        send(proc, {
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": {"name": "read-command", "arguments": {"command": "hostname"}},
        })
        call = result_of(receive(proc, 3, args.timeout))
        if call.get("isError"):
            raise RuntimeError(f"read-command is geweigerd of mislukt: {call}")
        text = "\n".join(
            part.get("text", "")
            for part in call.get("content", [])
            if part.get("type") == "text"
        ).strip()
        if not text:
            raise RuntimeError("read-command gaf geen tekstuele hostname-output")
        print("OK: read-command hostname via SSH")
        print(text)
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
