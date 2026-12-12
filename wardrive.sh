#!/bin/bash
# wardrive — one command to run a kismet scan AND the live dashboard together.
#
#   wardrive [interface]
#
# If no interface is given it auto-picks a monitor-capable USB adapter (the
# first non-builtin wlan, else wlan0). Press Ctrl-C once to stop the scan, the
# dashboard, and restore normal wifi.

REPO="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
LOGDIR="$HOME/kismet-logs"
PORT=5050

GREEN="\e[32m"; YELLOW="\e[33m"; RESET="\e[0m"
say()  { echo -e "${GREEN}==>${RESET} $1"; }
warn() { echo -e "${YELLOW}-->${RESET} $1"; }

# ---- pick the wifi interface ----
IFACE="$1"
if [ -z "$IFACE" ]; then
    IFACE=$(iw dev 2>/dev/null | awk '/Interface/{print $2}' | grep -vx wlan0 | head -1)
    IFACE="${IFACE:-wlan0}"
    warn "no interface given — using ${IFACE} (pass one explicitly to override)"
fi

mkdir -p "$LOGDIR"

# ---- cleanup on exit: stop dashboard, restore managed wifi ----
DASH_PID=""
cleanup() {
    echo
    say "stopping..."
    [ -n "$DASH_PID" ] && kill "$DASH_PID" 2>/dev/null
    sudo ip link set "$IFACE" down 2>/dev/null
    sudo iw dev "$IFACE" set type managed 2>/dev/null
    sudo ip link set "$IFACE" up 2>/dev/null
    sudo systemctl restart NetworkManager 2>/dev/null \
        || sudo systemctl restart networking 2>/dev/null
    say "wifi restored on ${IFACE} — bye"
}
trap cleanup INT TERM EXIT

# ---- GPS check (informational, never blocks) ----
if command -v gpspipe >/dev/null 2>&1; then
    if timeout 4 gpspipe -w -n 15 2>/dev/null | grep -q '"mode":[23]'; then
        say "GPS: fix acquired"
    else
        warn "GPS: no fix yet — networks may log without coordinates (check: cgps -s)"
    fi
else
    warn "GPS: gpsd tools not found — install gpsd-clients for location logging"
fi

# ---- monitor mode ----
say "enabling monitor mode on ${IFACE}..."
sudo ip link set "$IFACE" down
sudo iw dev "$IFACE" set type monitor
sudo ip link set "$IFACE" up
if ! iw dev "$IFACE" info 2>/dev/null | grep -q 'type monitor'; then
    warn "could not confirm monitor mode on ${IFACE} — is it the right adapter? (iw dev)"
fi

# ---- make sure flask is present for the dashboard ----
if ! python3 -c 'import flask' 2>/dev/null; then
    say "installing flask for the dashboard..."
    pip3 install flask --break-system-packages 2>/dev/null \
        || pip3 install flask 2>/dev/null \
        || sudo apt-get install -y python3-flask
fi

# ---- start the dashboard in the background ----
say "starting dashboard..."
python3 "$REPO/app.py" > /tmp/wardrive-dashboard.log 2>&1 &
DASH_PID=$!

IP=$(hostname -I 2>/dev/null | awk '{print $1}')
echo
echo    "=================== wardrive ===================="
echo -e " live kismet map : ${GREEN}http://localhost:2501${RESET}   (or http://${IP}:2501)"
echo -e " dashboard       : ${GREEN}http://localhost:${PORT}${RESET}   (or http://${IP}:${PORT})"
echo    " logs            : ${LOGDIR}"
echo    " stop everything : Ctrl-C"
echo    "================================================="
echo

# ---- run kismet in the foreground; Ctrl-C triggers cleanup ----
cd "$LOGDIR" && kismet -c "$IFACE"
