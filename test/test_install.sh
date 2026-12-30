#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $EUID -ne 0 ]]; then
  echo "Installertests overgeslagen: voer ze als root uit met sudo bash test/test_install.sh." >&2
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
MOCK_BIN="$TMP/bin"
TEST_TARGET_USER="ssh-mcp-test"
mkdir -p "$MOCK_BIN"
export TEST_TARGET_USER

cat > "$MOCK_BIN/id" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-gn" ]]; then
  case "${2:-}" in
    testuser) echo testgroup ;;
    root) echo rootgroup ;;
    "$TEST_TARGET_USER") echo targetgroup ;;
    *) exit 1 ;;
  esac
  exit 0
fi
case "${1:-}" in
  testuser|root) exit 0 ;;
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
  root) printf 'root:x:0:0::%s:/bin/bash\n' "$TEST_TARGET_HOME" ;;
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
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_LOG/usermod.log"
EOF

cat > "$MOCK_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_LOG/systemctl.log"
if [[ "${1:-}" == "cat" && "${2:-}" == "sshd.service" ]]; then
  exit 1
fi
exit 0
EOF

cat > "$MOCK_BIN/npm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_LOG/npm.log"
EOF

cat > "$MOCK_BIN/apt-get" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_LOG/apt-get.log"
EOF

cat > "$MOCK_BIN/node" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${2:-}" in
  *'split(".")[0]'*) printf '22\n' ;;
  *'split(".")[1]'*) printf '0\n' ;;
  *) printf 'v22.0.0\n' ;;
esac
EOF

cat > "$MOCK_BIN/ssh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MOCK_BIN/sshd" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-T" ]]; then
  if [[ -f "$SSH_MCP_SSHD_DROPIN_DIR/ssh-mcp-root.conf" && "$(cat "$SSH_MCP_SSHD_DROPIN_DIR/ssh-mcp-root.conf")" == "PermitRootLogin prohibit-password" ]]; then
    printf 'permitrootlogin prohibit-password\n'
  else
    printf 'permitrootlogin %s\n' "${MOCK_PERMIT_ROOT_LOGIN:-prohibit-password}"
  fi
fi
if [[ "${1:-}" == "-t" && "${MOCK_SSHD_TEST_FAIL:-0}" == "1" ]]; then
  exit 1
fi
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
export SSH_MCP_VERSION=2.35.0

setup_case() {
  local name="$1"
  local case_dir="$TMP/$name"
  TEST_LOG="$case_dir/log"
  TEST_INSTALL_HOME="$case_dir/install-home"
  TEST_TARGET_HOME="$case_dir/target-home"
  mkdir -p "$TEST_LOG" "$TEST_INSTALL_HOME" "$TEST_TARGET_HOME" "$case_dir/systemd" "$case_dir/sshd"
  export TEST_LOG TEST_INSTALL_HOME TEST_TARGET_HOME
  export SSH_MCP_STATE_DIR="$case_dir/state"
  export SSH_MCP_SYSTEMD_DIR="$case_dir/systemd"
  export SSH_MCP_SSHD_DROPIN_DIR="$case_dir/sshd"
  export MOCK_PERMIT_ROOT_LOGIN=prohibit-password
  export MOCK_SSHD_TEST_FAIL=0
  unset SSH_MCP_TARGET_USER SSH_MCP_ALLOW_EXISTING_USER SSH_MCP_MIGRATE_TO_ADMIN
}

setup_case root-fresh
bash install.sh > "$TEST_LOG/first.log"

KEY="$TEST_INSTALL_HOME/.ssh/ssh-mcp-ed25519"
CONFIG_DIR="$TEST_INSTALL_HOME/.config/ssh-mcp"
CONFIG="$CONFIG_DIR/config.toml"
AUTH_KEYS="$TEST_TARGET_HOME/.ssh/authorized_keys"
[[ -f "$KEY" && -f "$KEY.pub" ]]
[[ -f "$AUTH_KEYS" && -f "$CONFIG" ]]
[[ "$(stat -c '%a' "$CONFIG_DIR")" == "700" ]]
[[ "$(stat -c '%a' "$CONFIG")" == "600" ]]
[[ "$(stat -c '%a' "$KEY")" == "600" ]]
grep -qF 'ssh-ed25519 AAAATEST' "$AUTH_KEYS"
grep -qF '# ssh-mcp-installer: admin-write-v2' "$CONFIG"
grep -qF 'role = "admin"' "$CONFIG"
grep -qF 'readOnly = false' "$CONFIG"
grep -qF 'approvalPolicy = "ask-all"' "$CONFIG"
grep -qF 'user = "root"' "$CONFIG"
grep -qF "keyRef = '$KEY'" "$CONFIG"
grep -qF 'prod = ["read-only", "safe", "destructive", "privileged"]' "$CONFIG"
grep -qF 'ssh-mcp@2.35.0' "$TEST_LOG/npm.log"
grep -qF 'enable --now ssh' "$TEST_LOG/systemctl.log"
[[ ! -e "$TEST_LOG/apt-get.log" ]]
[[ ! -e "$SSH_MCP_SSHD_DROPIN_DIR/ssh-mcp-root.conf" ]]

printf '\n# behoud-mij\n' >> "$CONFIG"
bash install.sh > "$TEST_LOG/second.log"
grep -qF '# behoud-mij' "$CONFIG"
[[ "$(grep -cF 'ssh-ed25519 AAAATEST' "$AUTH_KEYS")" == "1" ]]

setup_case root-login-enable
export MOCK_PERMIT_ROOT_LOGIN=no
bash install.sh > "$TEST_LOG/install.log"
grep -qF 'PermitRootLogin prohibit-password' "$SSH_MCP_SSHD_DROPIN_DIR/ssh-mcp-root.conf"
grep -qF 'reload ssh' "$TEST_LOG/systemctl.log"
grep -qF 'user = "root"' "$TEST_INSTALL_HOME/.config/ssh-mcp/config.toml"

setup_case root-dropin-conflict
export MOCK_PERMIT_ROOT_LOGIN=no
printf 'PermitRootLogin no\n' > "$SSH_MCP_SSHD_DROPIN_DIR/ssh-mcp-root.conf"
if bash install.sh > "$TEST_LOG/refused.log" 2>&1; then
  echo "Installer overschreef ten onrechte een afwijkende sshd-dropin." >&2
  exit 1
fi
grep -qF 'afwijkende inhoud' "$TEST_LOG/refused.log"
[[ "$(cat "$SSH_MCP_SSHD_DROPIN_DIR/ssh-mcp-root.conf")" == "PermitRootLogin no" ]]

setup_case root-invalid-sshd
export MOCK_PERMIT_ROOT_LOGIN=no
export MOCK_SSHD_TEST_FAIL=1
if bash install.sh > "$TEST_LOG/refused.log" 2>&1; then
  echo "Installer accepteerde ten onrechte een ongeldige sshd-configuratie." >&2
  exit 1
fi
grep -qF 'teruggedraaid' "$TEST_LOG/refused.log"
[[ ! -e "$SSH_MCP_SSHD_DROPIN_DIR/ssh-mcp-root.conf" ]]

setup_case migration
CONFIG_DIR="$TEST_INSTALL_HOME/.config/ssh-mcp"
CONFIG="$CONFIG_DIR/config.toml"
mkdir -p "$CONFIG_DIR"
cat > "$CONFIG" <<'EOF'
[defaults]
defaultProfile = "pi"
[[profiles]]
name = "pi"
user = "ssh-mcp"
role = "viewer"
readOnly = true
EOF
chmod 600 "$CONFIG"
if bash install.sh > "$TEST_LOG/refused.log" 2>&1; then
  echo "Installer overschreef ten onrechte een oude configuratie zonder migratiesvlag." >&2
  exit 1
fi
grep -qF 'Bestaande configuratie gevonden' "$TEST_LOG/refused.log"
grep -qF 'SSH_MCP_MIGRATE_TO_ADMIN=1' "$TEST_LOG/refused.log"
grep -qF 'role = "viewer"' "$CONFIG"
[[ ! -e "$TEST_INSTALL_HOME/.ssh/ssh-mcp-ed25519" ]]

export SSH_MCP_MIGRATE_TO_ADMIN=1
bash install.sh > "$TEST_LOG/migrated.log"
grep -qF 'role = "admin"' "$CONFIG"
grep -qF 'readOnly = false' "$CONFIG"
grep -qF 'user = "root"' "$CONFIG"
mapfile -t BACKUPS < <(find "$CONFIG_DIR" -maxdepth 1 -type f -name 'config.toml.pre-admin-*.bak' -print)
[[ "${#BACKUPS[@]}" == "1" ]]
grep -qF 'role = "viewer"' "${BACKUPS[0]}"
[[ "$(stat -c '%a' "${BACKUPS[0]}")" == "600" ]]

setup_case other-user
export SSH_MCP_TARGET_USER="$TEST_TARGET_USER"
bash install.sh > "$TEST_LOG/created.log"
grep -qF -- '--create-home --shell /bin/bash' "$TEST_LOG/useradd.log"
[[ "$(cat "$SSH_MCP_STATE_DIR/target-user")" == "$TEST_TARGET_USER" ]]
CONFIG="$TEST_INSTALL_HOME/.config/ssh-mcp/config.toml"
grep -qF "user = \"$TEST_TARGET_USER\"" "$CONFIG"
grep -qF 'role = "admin"' "$CONFIG"
printf '\n# behoud-andere-gebruiker\n' >> "$CONFIG"

export SSH_MCP_STATE_DIR="$TMP/empty-state"
if bash install.sh > "$TEST_LOG/refused.log" 2>&1; then
  echo "Installer accepteerde ten onrechte een onbekende bestaande gebruiker." >&2
  exit 1
fi
grep -qF 'bestaat al' "$TEST_LOG/refused.log"
export SSH_MCP_ALLOW_EXISTING_USER=1
bash install.sh > "$TEST_LOG/allowed.log"
grep -qF 'bewust accepteren' "$TEST_LOG/allowed.log"
grep -qF '# behoud-andere-gebruiker' "$CONFIG"

echo "Installertests: root, schrijven, SSH-policy, migratie, back-up, idempotentie en gebruikersbeveiliging groen."
