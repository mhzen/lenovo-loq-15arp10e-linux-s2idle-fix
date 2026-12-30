#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
    echo "Error: please run as root (e.g., sudo ./uninstall.sh)." >&2
    exit 1
fi

rm -f /etc/udev/rules.d/99-lenovo-bat-alarm.rules
rm -f /usr/lib/systemd/system-sleep/lenovo-bat-alarm

udevadm control --reload-rules

echo "Uninstalled Lenovo LOQ 15ARP10E s2idle fix."
echo "Reboot to restore the kernel's default BAT0 alarm value."
