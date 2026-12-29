#!/usr/bin/env python3
"""Small stdio MCP double used only by the local verify.py tests."""

import json
import os
import sys


if not any(argument.startswith("--config=") for argument in sys.argv[1:]):
    print("--config needs a path: --config=<path>", file=sys.stderr)
    sys.exit(2)


for line in sys.stdin:
    message = json.loads(line)
    method = message.get("method")
    request_id = message.get("id")

    if method == "notifications/initialized":
        continue

    if method == "initialize":
        result = {
            "protocolVersion": message["params"]["protocolVersion"],
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "mock-ssh-mcp", "version": "1.0"},
        }
    elif method == "tools/list":
        result = {
            "tools": [
                {
                    "name": "read-command",
                    "description": "Mock read-only command",
                    "inputSchema": {"type": "object"},
                }
            ]
        }
    elif method == "tools/call":
        failed = os.environ.get("MOCK_SSH_MCP_FAIL") == "1"
        result = {
            "content": [{"type": "text", "text": "mock-fout" if failed else "mock-pi"}],
            "isError": failed,
        }
    else:
        if request_id is None:
            continue
        response = {
            "jsonrpc": "2.0",
            "id": request_id,
            "error": {"code": -32601, "message": "Unknown method"},
        }
        print(json.dumps(response), flush=True)
        continue

    if request_id is not None:
        print(json.dumps({"jsonrpc": "2.0", "id": request_id, "result": result}), flush=True)
