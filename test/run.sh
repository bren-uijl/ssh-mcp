#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

for script in install.sh test/run.sh test/secret-scan.sh test/test_install.sh; do
  bash -n "$script"
done
python3 -m py_compile verify.py test/mock_ssh_mcp.py test/test_verify.py
python3 -m unittest discover -s test -p 'test_*.py' -v
bash test/test_install.sh
bash test/secret-scan.sh
