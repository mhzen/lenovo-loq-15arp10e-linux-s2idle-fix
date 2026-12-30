#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: please run as root (e.g., sudo ./install.sh)." >&2
    exit 1
fi

install -Dm644 \
    "${SCRIPT_DIR}/files/etc/udev/rules.d/99-lenovo-bat-alarm.rules" \
    /etc/udev/rules.d/99-lenovo-bat-alarm.rules

install -Dm755 \
    "${SCRIPT_DIR}/files/usr/lib/systemd/system-sleep/lenovo-bat-alarm" \
    /usr/lib/systemd/system-sleep/lenovo-bat-alarm

udevadm control --reload-rules
udevadm trigger -s power_supply -a alarm || true

if [[ -w /sys/class/power_supply/BAT0/alarm ]]; then
    echo 0 > /sys/class/power_supply/BAT0/alarm
fi

echo "Installed Lenovo LOQ 15ARP10E s2idle fix."
if [[ -r /sys/class/power_supply/BAT0/alarm ]]; then
    echo "Current /sys/class/power_supply/BAT0/alarm: $(cat /sys/class/power_supply/BAT0/alarm)"
fi
