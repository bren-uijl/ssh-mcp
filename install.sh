#!/usr/bin/env bash
set -euo pipefail

VERSION="${SSH_MCP_VERSION:-2.35.0}"
TARGET_USER="${SSH_MCP_TARGET_USER:-ssh-mcp}"
PROFILE_NAME="${SSH_MCP_PROFILE_NAME:-pi}"
STATE_DIR="${SSH_MCP_STATE_DIR:-/var/lib/ssh-mcp-installer}"
SYSTEMD_DIR="${SSH_MCP_SYSTEMD_DIR:-/run/systemd/system}"
PREFIX="[ssh-mcp]"

info() {
  printf '%s %s\n' "$PREFIX" "$*"
}

fail() {
  printf '%s FOUT: %s\n' "$PREFIX" "$*" >&2
  exit 1
}

[[ $EUID -eq 0 ]] || fail "Start de installer met: sudo bash install.sh"
INSTALL_USER="${SUDO_USER:-}"
[[ -n "$INSTALL_USER" && "$INSTALL_USER" != "root" ]] || fail "Run sudo vanuit je gewone account, niet vanuit een root-shell."
id "$INSTALL_USER" >/dev/null 2>&1 || fail "Onbekende gebruikersaccount: $INSTALL_USER"
[[ "$TARGET_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] || fail "Ongeldige gebruikersnaam voor het SSH-doel."
[[ "$TARGET_USER" != "root" && "$TARGET_USER" != "$INSTALL_USER" ]] || fail "Het SSH-doel moet een aparte, niet-root gebruiker zijn."
[[ "$PROFILE_NAME" =~ ^[A-Za-z0-9_-]+$ ]] || fail "Ongeldige profielnaam."
command -v apt-get >/dev/null 2>&1 || fail "Deze installer ondersteunt Debian en Raspberry Pi OS met apt-get."

packages=()
command -v node >/dev/null 2>&1 || packages+=(nodejs)
command -v npm >/dev/null 2>&1 || packages+=(npm)
command -v ssh >/dev/null 2>&1 || packages+=(openssh-client)
command -v sshd >/dev/null 2>&1 || packages+=(openssh-server)
command -v python3 >/dev/null 2>&1 || packages+=(python3)

if (( ${#packages[@]} > 0 )); then
  info "Installeer ontbrekende systeempakketten: ${packages[*]}"
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}"
fi

NODE_MAJOR="$(node -p 'Number(process.versions.node.split(".")[0])')"
NODE_MINOR="$(node -p 'Number(process.versions.node.split(".")[1])')"
if (( NODE_MAJOR < 20 || (NODE_MAJOR == 20 && NODE_MINOR < 6) )); then
  fail "Node.js $(node -p 'process.versions.node') is te oud. Installeer Node.js 20.6 of nieuwer en voer de installer opnieuw uit."
fi
info "Node.js $(node -p 'process.versions.node') is geschikt."

[[ -d "$SYSTEMD_DIR" ]] || fail "systemd is niet actief. Start deze installer op een normale Raspberry Pi OS-installatie."
if systemctl cat ssh.service >/dev/null 2>&1; then
  systemctl enable --now ssh
elif systemctl cat sshd.service >/dev/null 2>&1; then
  systemctl enable --now sshd
else
  fail "Geen SSH-serverdienst gevonden na installatie van openssh-server."
fi

info "Installeer ssh-mcp versie $VERSION via npm."
npm install -g --no-fund "ssh-mcp@$VERSION"

INSTALL_HOME="$(getent passwd "$INSTALL_USER" | cut -d: -f6)"
INSTALL_GROUP="$(id -gn "$INSTALL_USER")"
[[ "$INSTALL_HOME" == /* && -d "$INSTALL_HOME" ]] || fail "Kan de home-map van $INSTALL_USER niet vinden."

if id "$TARGET_USER" >/dev/null 2>&1; then
  if [[ -f "$STATE_DIR/target-user" ]] && [[ "$(cat "$STATE_DIR/target-user")" == "$TARGET_USER" ]]; then
    info "Bestaande doelgebruiker $TARGET_USER hergebruiken."
  elif [[ "${SSH_MCP_ALLOW_EXISTING_USER:-0}" == "1" ]]; then
    info "Bestaande doelgebruiker $TARGET_USER bewust accepteren."
  else
    fail "Doelgebruiker $TARGET_USER bestaat al. Kies een andere naam met SSH_MCP_TARGET_USER, of zet SSH_MCP_ALLOW_EXISTING_USER=1 als je die account bewust wilt gebruiken."
  fi
else
  useradd --create-home --shell /bin/bash "$TARGET_USER"
  usermod --password '*' "$TARGET_USER"
  install -d -m 700 "$STATE_DIR"
  printf '%s\n' "$TARGET_USER" > "$STATE_DIR/target-user"
  chmod 600 "$STATE_DIR/target-user"
  info "Aparte doelgebruiker $TARGET_USER aangemaakt, zonder wachtwoord en zonder sudo."
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
TARGET_GROUP="$(id -gn "$TARGET_USER")"
[[ "$TARGET_HOME" == /* && -d "$TARGET_HOME" ]] || fail "Kan de home-map van $TARGET_USER niet vinden."

KEY_PATH="$INSTALL_HOME/.ssh/ssh-mcp-ed25519"
[[ "$KEY_PATH" != *"'"* ]] || fail "De sleutelpad mag geen apostrof bevatten."
[[ ! -L "$KEY_PATH" && ! -L "$KEY_PATH.pub" ]] || fail "De SSH-sleutel mag geen symlink zijn."
install -d -m 700 -o "$INSTALL_USER" -g "$INSTALL_GROUP" "$INSTALL_HOME/.ssh"
if [[ ! -f "$KEY_PATH" ]]; then
  runuser -u "$INSTALL_USER" -- ssh-keygen -q -t ed25519 -N '' -C "ssh-mcp-$PROFILE_NAME" -f "$KEY_PATH"
  info "Nieuwe ed25519-sleutel aangemaakt voor $INSTALL_USER."
fi
[[ -f "$KEY_PATH" && -f "$KEY_PATH.pub" ]] || fail "De SSH-sleutel of zijn publieke sleutel ontbreekt."

[[ ! -L "$TARGET_HOME/.ssh" ]] || fail "De .ssh-map van het SSH-doel mag geen symlink zijn."
install -d -m 700 -o "$TARGET_USER" -g "$TARGET_GROUP" "$TARGET_HOME/.ssh"
AUTH_KEYS="$TARGET_HOME/.ssh/authorized_keys"
[[ ! -L "$AUTH_KEYS" ]] || fail "authorized_keys mag geen symlink zijn."
touch "$AUTH_KEYS"
chown "$TARGET_USER:$TARGET_GROUP" "$AUTH_KEYS"
chmod 600 "$AUTH_KEYS"
PUBKEY="$(cat "$KEY_PATH.pub")"
if ! grep -qF -- "$PUBKEY" "$AUTH_KEYS"; then
  printf '%s\n' "$PUBKEY" >> "$AUTH_KEYS"
  info "Publieke sleutel toegevoegd aan $TARGET_USER."
fi

CONFIG_DIR="$INSTALL_HOME/.config/ssh-mcp"
CONFIG_FILE="$CONFIG_DIR/config.toml"
runuser -u "$INSTALL_USER" -- mkdir -p "$CONFIG_DIR"
chown "$INSTALL_USER:$INSTALL_GROUP" "$CONFIG_DIR"
chmod 700 "$CONFIG_DIR"
[[ ! -L "$CONFIG_FILE" ]] || fail "De configuratie mag geen symlink zijn."

if [[ ! -e "$CONFIG_FILE" ]]; then
  cat > "$CONFIG_FILE" <<EOF
[defaults]
defaultProfile = "$PROFILE_NAME"
approvalMode = "ask-all"
commandQuotaPerDay = 200

[[profiles]]
name = "$PROFILE_NAME"
host = "127.0.0.1"
port = 22
user = "$TARGET_USER"
auth = "key"
keyRef = '$KEY_PATH'
group = "prod"
role = "viewer"
readOnly = true
approvalPolicy = "ask-all"
commandQuotaPerDay = 200
EOF
  info "Read-only configuratie aangemaakt op $CONFIG_FILE."
else
  info "Bestaande configuratie behouden: $CONFIG_FILE"
fi
chown "$INSTALL_USER:$INSTALL_GROUP" "$CONFIG_FILE"
chmod 600 "$CONFIG_FILE"

info "Klaar. Het profiel '$PROFILE_NAME' is read-only en verbindt alleen met 127.0.0.1 als $TARGET_USER."
if [[ -f "$PWD/verify.py" ]]; then
  info "Test nu als $INSTALL_USER met: python3 $PWD/verify.py"
else
  info "Test daarna met verify.py uit deze repository, zonder sudo."
fi
