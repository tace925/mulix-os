#!/bin/bash
# mulix-setup.sh - turns a fresh minimal Debian into a Mulix TV box.
#
# Run as root on a new Debian 13 install (software selection: only "SSH server"
# and "standard system utilities"), with a normal user already created.
#
#   su -
#   curl -fsSL https://raw.githubusercontent.com/tace925/mulix-os/main/mulix-setup.sh -o mulix-setup.sh
#   bash mulix-setup.sh            # uses user "mulix"
#   bash mulix-setup.sh --user tv --url https://mulix-v1.netlify.app --reboot
#
# Safe to run again: it only rewrites the files it owns (old ones are saved as *.bak).

set -euo pipefail

MULIX_USER="mulix"
MULIX_URL="https://mulix-v1.netlify.app"
DO_REBOOT=0

while [ $# -gt 0 ]; do
  case "$1" in
    --user)   MULIX_USER="${2:?--user needs a name}"; shift 2 ;;
    --url)    MULIX_URL="${2:?--url needs an address}"; shift 2 ;;
    --reboot) DO_REBOOT=1; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)"; exit 1 ;;
  esac
done

say()  { printf '\n==> %s\n' "$*"; }
fail() { printf '\nSTOPPED: %s\n' "$*" >&2; exit 1; }

# ---------- checks ----------
[ "$(id -u)" -eq 0 ] || fail "Run this as root. Type: su -"
id "$MULIX_USER" >/dev/null 2>&1 || fail "User '$MULIX_USER' does not exist. Create it first (adduser $MULIX_USER) or pass --user NAME."
case "$MULIX_URL" in https://*|http://*) ;; *) fail "The address must start with https:// (got: $MULIX_URL)";; esac
if [ -r /etc/os-release ]; then
  . /etc/os-release
  [ "${ID:-}" = "debian" ] || echo "Warning: this is '${ID:-unknown}', not Debian. Continuing anyway."
fi

USER_HOME="$(getent passwd "$MULIX_USER" | cut -d: -f6)"
[ -d "$USER_HOME" ] || fail "Home folder $USER_HOME not found."
GROUP="$(id -gn "$MULIX_USER")"

backup() { [ -f "$1" ] && cp -p "$1" "$1.bak" || true; }

# ---------- 1. packages ----------
if [ "${MULIX_SKIP_APT:-0}" != "1" ]; then
  say "Installing packages (this takes a few minutes)"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y sudo xorg xinit openbox chromium unclutter x11-xserver-utils curl nano
else
  say "Skipping package install (MULIX_SKIP_APT=1)"
fi

# ---------- 2. the address Mulix opens ----------
say "Saving the Mulix address: $MULIX_URL"
mkdir -p /etc/mulix
printf '%s\n' "$MULIX_URL" > /etc/mulix/url

# ---------- 3. what X starts: Mulix in full-screen browser ----------
say "Writing $USER_HOME/.xinitrc"
backup "$USER_HOME/.xinitrc"
cat > "$USER_HOME/.xinitrc" <<'EOF'
#!/bin/sh
# Started by startx. When the browser closes, X ends and the TV logs in again.
xset s off
xset -dpms
xset s noblank
unclutter -idle 1 -root &
openbox &
URL="$(cat /etc/mulix/url 2>/dev/null || echo https://mulix-v1.netlify.app)"
exec chromium --kiosk --noerrdialogs --disable-infobars --no-first-run \
  --disable-session-crashed-bubble --password-store=basic "$URL"
EOF
chmod 755 "$USER_HOME/.xinitrc"

# ---------- 4. start X by itself on the first screen ----------
say "Writing $USER_HOME/.bash_profile"
backup "$USER_HOME/.bash_profile"
cat > "$USER_HOME/.bash_profile" <<'EOF'
# Start Mulix on the first text screen (tty1).
# Maintenance: create a file named ~/.no-kiosk to stop this (and delete it to turn Mulix back on).
if [ -z "$DISPLAY" ] && [ "$(tty)" = "/dev/tty1" ] && [ ! -f "$HOME/.no-kiosk" ]; then
  exec startx
fi
EOF
chown "$MULIX_USER:$GROUP" "$USER_HOME/.xinitrc" "$USER_HOME/.bash_profile"

# ---------- 5. log in by itself ----------
say "Turning on automatic login for $MULIX_USER on tty1"
mkdir -p /etc/systemd/system/getty@tty1.service.d
cat > /etc/systemd/system/getty@tty1.service.d/autologin.conf <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin $MULIX_USER --noclear %I \$TERM
EOF
if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload || true
fi

# ---------- 6. allow admin commands for the TV user ----------
if getent group sudo >/dev/null 2>&1; then
  usermod -aG sudo "$MULIX_USER"
fi

# ---------- done ----------
say "Finished. Checking the files"
printf '  %s\n' "$USER_HOME/.xinitrc" "$USER_HOME/.bash_profile" \
  /etc/systemd/system/getty@tty1.service.d/autologin.conf /etc/mulix/url
for f in "$USER_HOME/.xinitrc" "$USER_HOME/.bash_profile" \
         /etc/systemd/system/getty@tty1.service.d/autologin.conf /etc/mulix/url; do
  [ -s "$f" ] || fail "$f is missing or empty"
done
grep -q '^\[Service\]' /etc/systemd/system/getty@tty1.service.d/autologin.conf || fail "autologin.conf looks wrong"

cat <<MSG

All set. After a restart this machine logs in as '$MULIX_USER' and opens Mulix full screen.
  - Change the address any time:  echo https://new-address | sudo tee /etc/mulix/url
  - Maintenance mode:             touch ~/.no-kiosk   (then reboot; delete the file to turn Mulix back on)
  - Text login while Mulix runs:  Ctrl+Alt+F2

MSG

if [ "$DO_REBOOT" -eq 1 ]; then
  say "Restarting in 5 seconds (Ctrl+C to cancel)"
  sleep 5
  reboot
else
  echo "Restart with:  reboot"
fi