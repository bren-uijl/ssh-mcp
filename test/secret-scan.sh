#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if grep -RInE --exclude-dir=.git --exclude-dir=__pycache__ --exclude=secret-scan.sh \
  '(BEGIN [A-Z ]*PRIVATE KEY|gh[pousr]_[A-Za-z0-9]{20,}|npm_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})' .; then
  echo "Mogelijk geheim gevonden." >&2
  exit 1
fi

if grep -RInE --exclude-dir=.git --exclude-dir=__pycache__ --exclude=secret-scan.sh \
  '(uijl\.org|/root/|praatkamer|mistral_pubkey|\.token)' .; then
  echo "Privé-hostgegevens of interne routes gevonden." >&2
  exit 1
fi

echo "Geheimen- en privéscan: schoon."
