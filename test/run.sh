#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

bash -n install.sh
python3 -m py_compile verify.py test/mock_ssh_mcp.py test/test_verify.py
python3 -m unittest discover -s test -p 'test_*.py' -v
bash test/secret-scan.sh
