#!/usr/bin/env bash
set -euo pipefail

VERSION="${SSH_MCP_VERSION:-2.35.0}"
TARGET_USER="${SSH_MCP_TARGET_USER:-root}"
PROFILE_NAME="${SSH_MCP_PROFILE_NAME:-pi}"
STATE_DIR="${SSH_MCP_STATE_DIR:-/var/lib/ssh-mcp-installer}"
SYSTEMD_DIR="${SSH_MCP_SYSTEMD_DIR:-/run/systemd/system}"
SSHD_DROPIN_DIR="${SSH_MCP_SSHD_DROPIN_DIR:-/etc/ssh/sshd_config.d}"
CONFIG_MARKER="# ssh-mcp-installer: admin-write-v2"
MIGRATE_TO_ADMIN="${SSH_MCP_MIGRATE_TO_ADMIN:-0}"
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
[[ "$PROFILE_NAME" =~ ^[A-Za-z0-9_-]+$ ]] || fail "Ongeldige profielnaam."
[[ "$MIGRATE_TO_ADMIN" == "0" || "$MIGRATE_TO_ADMIN" == "1" ]] || fail "SSH_MCP_MIGRATE_TO_ADMIN moet 0 of 1 zijn."
command -v apt-get >/dev/null 2>&1 || fail "Deze installer ondersteunt Debian en Raspberry Pi OS met apt-get."

INSTALL_HOME="$(getent passwd "$INSTALL_USER" | cut -d: -f6)"
INSTALL_GROUP="$(id -gn "$INSTALL_USER")"
[[ "$INSTALL_HOME" == /* && -d "$INSTALL_HOME" ]] || fail "Kan de home-map van $INSTALL_USER niet vinden."
CONFIG_DIR="$INSTALL_HOME/.config/ssh-mcp"
CONFIG_FILE="$CONFIG_DIR/config.toml"
[[ ! -L "$CONFIG_DIR" && ! -L "$CONFIG_FILE" ]] || fail "De configuratiemap en configuratie mogen geen symlink zijn."

CONFIG_MODE="create"
if [[ -e "$CONFIG_FILE" ]]; then
  if grep -qF -- "$CONFIG_MARKER" "$CONFIG_FILE"; then
    CONFIG_MODE="keep"
  elif [[ "$MIGRATE_TO_ADMIN" == "1" ]]; then
    CONFIG_MODE="migrate"
  else
    fail "Bestaande configuratie gevonden op $CONFIG_FILE. Die wordt niet overschreven. Migreer bewust met: sudo env SSH_MCP_MIGRATE_TO_ADMIN=1 bash install.sh; de installer maakt dan eerst een back-up."
  fi
fi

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
SSH_SERVICE=""
if systemctl cat ssh.service >/dev/null 2>&1; then
  SSH_SERVICE="ssh"
  systemctl enable --now ssh
elif systemctl cat sshd.service >/dev/null 2>&1; then
  SSH_SERVICE="sshd"
  systemctl enable --now sshd
else
  fail "Geen SSH-serverdienst gevonden na installatie van openssh-server."
fi

info "Installeer ssh-mcp versie $VERSION via npm."
npm install -g --no-fund "ssh-mcp@$VERSION"

if id "$TARGET_USER" >/dev/null 2>&1; then
  if [[ "$TARGET_USER" == "root" ]]; then
    info "Root als SSH-doel gebruiken."
  elif [[ -f "$STATE_DIR/target-user" ]] && [[ "$(cat "$STATE_DIR/target-user")" == "$TARGET_USER" ]]; then
    info "Bestaande doelgebruiker $TARGET_USER hergebruiken."
  elif [[ "${SSH_MCP_ALLOW_EXISTING_USER:-0}" == "1" ]]; then
    info "Bestaande doelgebruiker $TARGET_USER bewust accepteren."
  else
    fail "Doelgebruiker $TARGET_USER bestaat al. Kies een andere naam met SSH_MCP_TARGET_USER, of zet SSH_MCP_ALLOW_EXISTING_USER=1 als je die account bewust wilt gebruiken."
  fi
else
  [[ ! -L "$STATE_DIR" ]] || fail "De statusmap mag geen symlink zijn."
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

if [[ "$TARGET_USER" == "root" ]]; then
  SSHD_BIN="$(command -v sshd || true)"
  [[ -n "$SSHD_BIN" ]] || fail "Kan sshd niet vinden om root-sleutellogin te controleren."
  PERMIT_ROOT_LOGIN="$("$SSHD_BIN" -T -C user=root,host=localhost,addr=127.0.0.1 2>/dev/null | awk '$1 == "permitrootlogin" { print $2; exit }')"
  case "$PERMIT_ROOT_LOGIN" in
    yes|prohibit-password|without-password)
      info "Root-sleutellogin is al toegestaan ($PERMIT_ROOT_LOGIN); bestaande SSH-policy blijft ongewijzigd."
      ;;
    *)
      [[ ! -L "$SSHD_DROPIN_DIR" ]] || fail "De sshd-dropinmap mag geen symlink zijn."
      SSHD_DROPIN="$SSHD_DROPIN_DIR/ssh-mcp-root.conf"
      [[ ! -L "$SSHD_DROPIN" ]] || fail "De sshd-dropin mag geen symlink zijn."
      install -d -m 755 "$SSHD_DROPIN_DIR"
      DROPIN_CREATED=0
      if [[ -e "$SSHD_DROPIN" ]]; then
        [[ "$(cat "$SSHD_DROPIN")" == "PermitRootLogin prohibit-password" ]] || fail "Bestaande sshd-dropin $SSHD_DROPIN heeft afwijkende inhoud en wordt niet overschreven. Pas root-sleutellogin handmatig aan."
      else
        printf 'PermitRootLogin prohibit-password\n' > "$SSHD_DROPIN"
        DROPIN_CREATED=1
      fi
      chmod 644 "$SSHD_DROPIN"
      if ! "$SSHD_BIN" -t; then
        if [[ "$DROPIN_CREATED" == "1" ]]; then
          rm -f -- "$SSHD_DROPIN"
        fi
        fail "De sshd-configuratie is ongeldig. Een nieuwe dropin is teruggedraaid; controleer de bestaande SSH-configuratie."
      fi
      if ! systemctl reload "$SSH_SERVICE"; then
        fail "Kon $SSH_SERVICE niet herladen. Controleer $SSHD_DROPIN en herlaad de SSH-dienst handmatig."
      fi
      PERMIT_ROOT_LOGIN="$("$SSHD_BIN" -T -C user=root,host=localhost,addr=127.0.0.1 2>/dev/null | awk '$1 == "permitrootlogin" { print $2; exit }')"
      [[ "$PERMIT_ROOT_LOGIN" == "prohibit-password" || "$PERMIT_ROOT_LOGIN" == "without-password" ]] || fail "Root-sleutellogin is na de wijziging nog niet actief. Controleer de Include-volgorde in sshd_config en herlaad $SSH_SERVICE handmatig."
      info "Root-sleutellogin aangezet met PermitRootLogin prohibit-password; wachtwoordlogin voor root is niet aangezet."
      ;;
  esac
fi

KEY_PATH="$INSTALL_HOME/.ssh/ssh-mcp-ed25519"
[[ "$KEY_PATH" != *"'"* ]] || fail "Het sleutelpad mag geen apostrof bevatten."
[[ ! -L "$INSTALL_HOME/.ssh" && ! -L "$KEY_PATH" && ! -L "$KEY_PATH.pub" ]] || fail "De SSH-map en sleutels mogen geen symlinks zijn."
install -d -m 700 -o "$INSTALL_USER" -g "$INSTALL_GROUP" "$INSTALL_HOME/.ssh"
if [[ ! -f "$KEY_PATH" ]]; then
  runuser -u "$INSTALL_USER" -- ssh-keygen -q -t ed25519 -N '' -C "ssh-mcp-$PROFILE_NAME" -f "$KEY_PATH"
  info "Nieuwe ed25519-sleutel aangemaakt voor $INSTALL_USER."
fi
[[ -f "$KEY_PATH" && -f "$KEY_PATH.pub" ]] || fail "De SSH-sleutel of zijn publieke sleutel ontbreekt."
chown "$INSTALL_USER:$INSTALL_GROUP" "$KEY_PATH" "$KEY_PATH.pub"
chmod 600 "$KEY_PATH"
chmod 644 "$KEY_PATH.pub"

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

runuser -u "$INSTALL_USER" -- mkdir -p "$CONFIG_DIR"
chown "$INSTALL_USER:$INSTALL_GROUP" "$CONFIG_DIR"
chmod 700 "$CONFIG_DIR"

write_config() {
  cat > "$CONFIG_FILE" <<EOF
$CONFIG_MARKER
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
role = "admin"
readOnly = false
approvalPolicy = "ask-all"
commandQuotaPerDay = 200

[policy.roleBindings.admin]
prod = ["read-only", "safe", "destructive", "privileged"]
EOF
}

case "$CONFIG_MODE" in
  create)
    write_config
    info "Admin- en schrijfconfiguratie aangemaakt op $CONFIG_FILE."
    ;;
  migrate)
    BACKUP_FILE="$CONFIG_DIR/config.toml.pre-admin-$(date +%Y%m%d%H%M%S)-$$.bak"
    [[ ! -e "$BACKUP_FILE" && ! -L "$BACKUP_FILE" ]] || fail "Back-upbestand bestaat al: $BACKUP_FILE"
    cp -- "$CONFIG_FILE" "$BACKUP_FILE"
    chown "$INSTALL_USER:$INSTALL_GROUP" "$BACKUP_FILE"
    chmod 600 "$BACKUP_FILE"
    write_config
    info "Oude configuratie backed-up naar $BACKUP_FILE en vervangen door admin/schrijftoegang."
    ;;
  keep)
    info "Bestaande admin-/schrijfconfiguratie behouden: $CONFIG_FILE"
    ;;
esac
chown "$INSTALL_USER:$INSTALL_GROUP" "$CONFIG_FILE"
chmod 600 "$CONFIG_FILE"

info "Klaar. De SSH-sleutel en configuratie voor '$PROFILE_NAME' als $TARGET_USER op 127.0.0.1 staan klaar. Controleer de werkelijke rechten met verify.py."
if [[ -f "$PWD/verify.py" ]]; then
  info "Test nu als $INSTALL_USER met: python3 $PWD/verify.py"
else
  info "Test daarna met verify.py uit deze repository, zonder sudo."
fi
