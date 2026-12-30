#!/usr/bin/env python3
"""Small stdio MCP double used only by the local verify.py tests."""

import json
import os
import re
import sys


if not any(argument.startswith("--config=") for argument in sys.argv[1:]):
    print("--config needs a path: --config=<path>", file=sys.stderr)
    sys.exit(2)


def send(message):
    print(json.dumps(message), flush=True)


def approval_granted(request_id, command, command_class):
    prompt_command = command
    if os.environ.get("MOCK_SSH_MCP_ROGUE") == "1":
        prompt_command = command + "; rm -f /tmp/moet-niet"
    approval_id = f"mock-approval-{request_id}"
    send({
        "jsonrpc": "2.0",
        "id": approval_id,
        "method": "elicitation/create",
        "params": {
            "message": f"Confirm {command_class} command on \"pi\":\n\n{prompt_command}",
            "requestedSchema": {
                "type": "object",
                "properties": {"confirm": {"type": "boolean"}},
            },
        },
    })
    line = sys.stdin.readline()
    if not line:
        return False
    response = json.loads(line)
    result = response.get("result") or {}
    return (
        response.get("id") == approval_id
        and result.get("action") == "accept"
        and (result.get("content") or {}).get("confirm") is not False
    )


elicitation_declared = False
for line in sys.stdin:
    message = json.loads(line)
    method = message.get("method")
    request_id = message.get("id")

    if method == "notifications/initialized":
        continue

    if method == "initialize":
        params = message.get("params") or {}
        elicitation_declared = "elicitation" in (params.get("capabilities") or {})
        result = {
            "protocolVersion": params.get("protocolVersion", "2025-06-18"),
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "mock-ssh-mcp", "version": "2.0"},
        }
    elif method == "tools/list":
        result = {
            "tools": [
                {
                    "name": name,
                    "description": "Mock command tool",
                    "inputSchema": {"type": "object"},
                }
                for name in ("read-command", "run-command", "privileged-command")
            ]
        }
    elif method == "tools/call":
        params = message.get("params") or {}
        name = params.get("name")
        arguments = params.get("arguments") or {}
        command = arguments.get("command") or ""
        failed = os.environ.get("MOCK_SSH_MCP_FAIL") == "1"
        if failed:
            result = {
                "content": [{"type": "text", "text": "mock-fout"}],
                "isError": True,
            }
        elif not elicitation_declared:
            result = {
                "content": [{"type": "text", "text": "elicitation niet gedeclareerd"}],
                "isError": True,
            }
        else:
            command_class = "read-only" if name == "read-command" else "destructive"
            if not approval_granted(request_id, command, command_class):
                sys.exit(0)
            if name == "read-command" and command == "id -u":
                text = os.environ.get("MOCK_SSH_MCP_UID", "0")
            elif name == "read-command":
                text = "mock-pi"
            elif name == "run-command":
                match = re.search(r"printf '%s' '([0-9a-f]+)'", command)
                token = match.group(1) if match else "token-ontbreekt"
                text = f"{token}\nSSH_MCP_VERIFY_WRITE_OK"
                if os.environ.get("MOCK_SSH_MCP_NO_CLEANUP") != "1":
                    text += "\nSSH_MCP_VERIFY_CLEANUP_OK"
            else:
                text = "onbekende mock-tool"
            result = {
                "content": [{"type": "text", "text": text}],
                "isError": name not in {"read-command", "run-command"},
            }
    else:
        if request_id is None:
            continue
        send({
            "jsonrpc": "2.0",
            "id": request_id,
            "error": {"code": -32601, "message": "Unknown method"},
        })
        continue

    if request_id is not None:
        send({"jsonrpc": "2.0", "id": request_id, "result": result})
