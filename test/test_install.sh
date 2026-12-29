#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
MOCK_BIN="$TMP/bin"
TEST_LOG="$TMP/log"
TEST_INSTALL_HOME="$TMP/home"
TEST_TARGET_HOME="$TMP/target"
TEST_TARGET_USER="ssh-mcp-test"
mkdir -p "$MOCK_BIN" "$TEST_LOG" "$TEST_INSTALL_HOME" "$TMP/systemd"
export TEST_LOG TEST_INSTALL_HOME TEST_TARGET_HOME TEST_TARGET_USER

cat > "$MOCK_BIN/id" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-gn" ]]; then
  case "${2:-}" in
    testuser) echo testgroup ;;
    "$TEST_TARGET_USER") echo targetgroup ;;
    *) exit 1 ;;
  esac
  exit 0
fi
case "${1:-}" in
  testuser) exit 0 ;;
  "$TEST_TARGET_USER") [[ -f "$TEST_TARGET_HOME/.created" ]] ;;
  *) exit 1 ;;
esac
EOF

cat > "$MOCK_BIN/getent" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == "passwd" ]] || exit 2
case "${2:-}" in
  testuser) printf 'testuser:x:1000:1000::%s:/bin/bash\n' "$TEST_INSTALL_HOME" ;;
  "$TEST_TARGET_USER") printf '%s:x:1001:1001::%s:/bin/bash\n' "$TEST_TARGET_USER" "$TEST_TARGET_HOME" ;;
  *) exit 2 ;;
esac
EOF

cat > "$MOCK_BIN/useradd" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_LOG/useradd.log"
mkdir -p "$TEST_TARGET_HOME"
touch "$TEST_TARGET_HOME/.created"
EOF

cat > "$MOCK_BIN/usermod" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_LOG/usermod.log"
EOF

cat > "$MOCK_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_LOG/systemctl.log"
EOF

cat > "$MOCK_BIN/npm" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_LOG/npm.log"
EOF

cat > "$MOCK_BIN/apt-get" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_LOG/apt-get.log"
EOF

cat > "$MOCK_BIN/ssh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MOCK_BIN/sshd" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MOCK_BIN/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
KEY=""
while (( $# > 0 )); do
  case "$1" in
    -f) KEY="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$KEY" ]]
printf 'test-only-not-a-real-key\n' > "$KEY"
printf 'ssh-ed25519 AAAATEST ssh-mcp-test\n' > "$KEY.pub"
chmod 600 "$KEY"
chmod 644 "$KEY.pub"
EOF

cat > "$MOCK_BIN/runuser" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == "-u" ]] || exit 2
shift 2
[[ "${1:-}" == "--" ]] && shift
export HOME="$TEST_INSTALL_HOME"
exec "$@"
EOF

cat > "$MOCK_BIN/install" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
args=()
while (( $# > 0 )); do
  case "$1" in
    -o|-g) shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done
exec /usr/bin/install "${args[@]}"
EOF

cat > "$MOCK_BIN/chown" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

chmod +x "$MOCK_BIN"/*
export PATH="$MOCK_BIN:$PATH"
export SUDO_USER=testuser
export SSH_MCP_TARGET_USER="$TEST_TARGET_USER"
export SSH_MCP_STATE_DIR="$TMP/state"
export SSH_MCP_SYSTEMD_DIR="$TMP/systemd"
export SSH_MCP_VERSION=2.35.0

bash install.sh > "$TEST_LOG/first.log"

KEY="$TEST_INSTALL_HOME/.ssh/ssh-mcp-ed25519"
CONFIG_DIR="$TEST_INSTALL_HOME/.config/ssh-mcp"
CONFIG="$CONFIG_DIR/config.toml"
AUTH_KEYS="$TEST_TARGET_HOME/.ssh/authorized_keys"
[[ -f "$KEY" && -f "$KEY.pub" ]]
[[ -f "$AUTH_KEYS" && -f "$CONFIG" ]]
[[ "$(stat -c '%a' "$CONFIG_DIR")" == "700" ]]
[[ "$(stat -c '%a' "$CONFIG")" == "600" ]]
[[ "$(cat "$TMP/state/target-user")" == "$TEST_TARGET_USER" ]]
grep -qF 'ssh-ed25519 AAAATEST' "$AUTH_KEYS"
grep -qF 'role = "viewer"' "$CONFIG"
grep -qF 'readOnly = true' "$CONFIG"
grep -qF 'approvalPolicy = "ask-all"' "$CONFIG"
grep -qF "user = \"$TEST_TARGET_USER\"" "$CONFIG"
grep -qF "keyRef = '$KEY'" "$CONFIG"
grep -qF 'ssh-mcp@2.35.0' "$TEST_LOG/npm.log"
[[ ! -e "$TEST_LOG/apt-get.log" ]]

printf '\n# behoud-mij\n' >> "$CONFIG"
bash install.sh > "$TEST_LOG/second.log"
grep -qF '# behoud-mij' "$CONFIG"
[[ "$(grep -cF 'ssh-ed25519 AAAATEST' "$AUTH_KEYS")" == "1" ]]

if SSH_MCP_STATE_DIR="$TMP/empty-state" bash install.sh > "$TEST_LOG/refused.log" 2>&1; then
  echo "Installer accepteerde ten onrechte een onbekende bestaande gebruiker." >&2
  exit 1
fi
grep -qF 'bestaat al' "$TEST_LOG/refused.log"

SSH_MCP_STATE_DIR="$TMP/empty-state" SSH_MCP_ALLOW_EXISTING_USER=1 bash install.sh > "$TEST_LOG/allowed.log"
grep -qF 'bewust accepteren' "$TEST_LOG/allowed.log"
grep -qF '# behoud-mij' "$CONFIG"

echo "Installertests: aanmaak, rechten, idempotentie en gebruikersbeveiliging groen."
