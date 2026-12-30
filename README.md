# Lenovo LOQ 15ARP10E `s2idle` fix

Fixes broken `s2idle` sleep, instant wakeups, `systemd-journald` watchdog crashes, and overnight battery drain on the Lenovo LOQ 15ARP10E (`83S0`).

Works with Secure Boot enabled and doesnt need custom ACPI tables, BIOS downgrade, or kernel parameters.

## The problem

A bug in Lenovo's `DSDT` (`BAT0.AJTP`) causes an unsigned underflow when discharging. Linux's default 10% battery alarm trips the EC alarm to `current_charge - 0.01 Wh`, making the EC fire `_Q58` every 500 ms forever. That loops `s2idle` on `IRQ 9` (or wakes it on `IRQ 7`), breaks `CLOCK_MONOTONIC` freezing, and drains the battery in ~3–4 hours (like it isn't sleeping basically).

Setting `/sys/class/power_supply/BAT0/alarm` to `0` disables the hardware trip point (`HT0L = 0; HT0H = 0`) and restores ~99% S0i3 sleep residency.

Details and traces: [docs/ANALYSIS.md](docs/ANALYSIS.md).

## Tested on

- Lenovo LOQ 15ARP10E (`83S0`), AMD Rembrandt + NVIDIA Ampere, BIOS `SUCN18WW`
- CachyOS (`linux-cachyos 7.4.0`)
- Ubuntu 26.04 (problem reproduced; fix not tested)

Likely affects other Lenovo LOQ / IdeaPad AMD laptops using the same LCFC `BAT0.AJTP` code.

## Install

```bash
git clone https://github.com/mhzen/lenovo-loq-15arp10e-linux-s2idle-fix.git
cd lenovo-loq-15arp10e-linux-s2idle-fix
sudo ./install.sh
```

Installs:
- `/etc/udev/rules.d/99-lenovo-bat-alarm.rules` (boot and power/battery events)
- `/usr/lib/systemd/system-sleep/lenovo-bat-alarm` (before suspend and after resume, since Linux resets the alarm on resume)

## Verify

```bash
# 1. Alarm should be 0
cat /sys/class/power_supply/BAT0/alarm

# 2. Suspend unplugged for ~60s, wake, then check S0i3 residency (µs)
cat /sys/power/suspend_stats/last_hw_sleep

# 3. Should have no "Last suspend didn't reach deepest state"
journalctl -b -k | grep -iE "amd_pmc|PM: suspend"
```

## Uninstall

```bash
sudo ./uninstall.sh
```

## License

[MIT](LICENSE)
