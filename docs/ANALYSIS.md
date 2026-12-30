# Lenovo LOQ 15ARP10E `s2idle` analysis

Note: AI was used to help investigate this issue.

Root cause, traces, and decompiled ASL for the `s2idle` suspend bug on the Lenovo LOQ 15ARP10E (`83S0`, BIOS `SUCN18WW`).

## 1. Environment

| Component | Details |
|---|---|
| Laptop | Lenovo LOQ 15ARP10E (`LENOVO 83S0 / LNVNB161216`) |
| BIOS | `SUCN18WW` (`04/22/2026`), Insyde EFI v2.8 |
| CPU / SoC | AMD Rembrandt (`amd_pmc` `AMDI0007:00`, SMU FW `69.71.0`) |
| Sleep mode | `s2idle` only (`ACPI: PM: (supports S0 S4 S5)`) |
| Battery | `BAT0` (`Sunwoda L24D3PF0`) |
| Kernels tested | `linux-cachyos 7.4.0-6`, Ubuntu 26.04 (problem only) |
| Secure Boot | Enabled |

## 2. Symptoms

On battery (discharging):

- 0% S0i3 residency: `last_hw_sleep` is `0` (or `112000`–`780000` µs), and `amd_pmc` logs `Last suspend didn't reach deepest state`.
- Instant wakeups (~2–3 s) or an infinite 2.56 s loop inside `s2idle_loop()`.
- `CLOCK_MONOTONIC` never freezes (`CLOCK_BOOTTIME - CLOCK_MONOTONIC` stays `0.000s`). Sleeps over 3 minutes hit systemd's `WatchdogSec` and crash `systemd-journald`, `systemd-timedated`, and `systemd-localed`.
- Heavy drain while suspended (~58% to 0% in 3h 19m).
- High `IRQ 9` (`gpe03`) rate while idle on battery (~30–46/s vs `0` on AC).

## 3. Root cause

### Tracing `s2idle` (`pm_debug_messages=1`)

`s2idle` loops every 2.56 s on `IRQ 9` (EC `gpe03`):

```text
PM: suspend-to-idle
amd_pmc: SMU idlemask s0i3: 0x8fff9eb5
Timekeeping suspended for 1.947 seconds
PM: Triggering wakeup from IRQ 9
ACPI: EC: ACPI EC GPE status set
ACPI: EC: ACPI EC GPE dispatched
ACPI: EC: ACPI EC work flushed
ACPI: PM: Rearming ACPI SCI for wakeup
PM: Triggering wakeup from IRQ 9          <-- re-fires ~44 µs later!
amd_pmc: SMU idlemask s0i3: 0x8fff9eb5    <-- 2.56 s later
ACPI: EC: ACPI EC GPE status set
ACPI: EC: ACPI EC GPE dispatched
ACPI: EC: ACPI EC work flushed
ACPI: PM: Rearming ACPI SCI for wakeup
PM: Triggering wakeup from IRQ 9          <-- repeats every 2.56 s until manual wake or dead battery
```

All SCI interrupts come from `gpe03` (`\_SB.PCI0.LPC0.EC0`):

```text
/sys/firmware/acpi/interrupts/gpe03: 7721 EN enabled unmasked
/sys/firmware/acpi/interrupts/sci:   7721
```

With `acpi.ec_no_wakeup=1` masking `IRQ 9`, S0i3 lasts ~2.1–3.5 s before `IRQ 7` (`pinctrl_amd` / `AMDI0030:00`, `GPIO 0`) wakes it:

```text
Timekeeping suspended for 2.148 seconds
PM: Triggering wakeup from IRQ 7
ACPI: PM: Wakeup unrelated to ACPI SCI
PM: resume from suspend-to-idle
...
GPIO 0 is active: 0x38057800
```

### EC dynamic debug (`ec.c`)

```bash
echo 'file ec.c +p' | sudo tee /sys/kernel/debug/dynamic_debug/control
```

Query `0x58` fires every 500 ms while awake and queues 5–6 deep during `s2idle`:

```text
586.739713  ACPI: EC: EC_DATA(R) = 0x58
586.739760  ACPI: EC: Query(0x58) scheduled
587.242588  ACPI: EC: EC_DATA(R) = 0x58
587.242638  ACPI: EC: Query(0x58) scheduled
587.743451  ACPI: EC: EC_DATA(R) = 0x58
587.743497  ACPI: EC: Query(0x58) scheduled
```

And during `s2idle`:

```text
648.864209  amd_pmc: SMU idlemask s0i3: 0x8fff9eb5
648.864509  ACPI: EC: ACPI EC GPE status set
648.864716  ACPI: EC: EC_DATA(R) = 0x58
648.864960  ACPI: EC: EC_DATA(R) = 0x58
648.865130  ACPI: EC: EC_DATA(R) = 0x58
648.865293  ACPI: EC: EC_DATA(R) = 0x58
648.865463  ACPI: EC: EC_DATA(R) = 0x58
648.865648  ACPI: PM: Rearming ACPI SCI for wakeup
648.865696  PM: Triggering wakeup from IRQ 9
```

### Decompiled `DSDT` and `SSDT23`

In `DSDT`, `_Q58` is a battery status notify:

```asl
Method (_Q58, 0, NotSerialized)  // _Qxx: EC Query, xx=0x00-0xFF
{
    Notify (BAT0, 0x80) // Status Change
}
```

In `SSDT23`, `GPIO 0` is the shared EC wake pin (`EC0.HWAK`) for lid (`0x14`/`0x30`), AC (`0x50`), battery (`0x90`), and power button (`Else`):

```asl
ElseIf (((Local0 & 0x90) == 0x90))
{
    Sleep (0x64)
    Local0 &= 0xFF6F
    \_SB.PCI0.LPC0.EC0.HWAK = Local0
    Notify (\_SB.PCI0.LPC0.EC0.BAT0, 0x80) // Status Change
}
```

The bug is in `BAT0.AJTP` / `BAT0._BTP` in `DSDT`:

```asl
Method (AJTP, 3, NotSerialized)
{
    Local0 = Arg1
    If ((Acquire (LFCM, 0xA000) == Zero))
    {
        Local1 = B1RC /* Current Remaining Capacity (in 10 mWh units) */
        Local2 = B1ST /* Battery Status (bit 0 = Discharging, bit 1 = Charging) */
        Local3 = (Local1 - Local0)
        If ((Local2 & 0x02))
        {
            Local0 += Local3
            If ((Arg2 > Zero))
            {
                Local0++
            }

            If ((Local0 <= Local1))
            {
                Local0 = (Local1 + One)
            }
        }
        ElseIf ((Local2 & One))
        {
            Local0 -= Local3
            If ((Local0 >= Local1))
            {
                Local0 = (Local1 - One)
            }
        }

        Release (LFCM)
    }

    Return (Local0)
}

Method (_BTP, 1, NotSerialized)  // _BTP: Battery Trip Point
{
    If (ECAV)
    {
        If ((Acquire (LFCM, 0xA000) == Zero))
        {
            If (Arg0)
            {
                Local0 = Zero
                Local1 = Arg0
                Divide (Local1, 0x0A, Local0, Local1)
                Release (LFCM)
                Local1 = AJTP (Zero, Local1, Local0)
                HT0L = (Local1 & 0xFF)
                HT0H = ((Local1 >> 0x08) & 0xFF)
            }
            Else
            {
                HT0L = Zero
                HT0H = Zero
            }
        }
    }
}
```

#### The underflow

`drivers/acpi/battery.c` sets `_BTP` (`/sys/class/power_supply/BAT0/alarm`) to 10% of `energy_full`, e.g. `5588 mWh` (`5588000` µWh).

At 58% discharging (`B1RC = 3254`, `B1ST & 1 == 1`):

1. `_BTP(5588)` divides by 10 and calls `AJTP(0, 558, 8)`.
2. `Local0 = 558`, `Local1 = 3254`, `Local3 = 3254 - 558 = 2696`.
3. `Local0 -= Local3` underflows 64-bit unsigned AML math (`558 - 2696` = `0xFFFFFFFFFFFFF7A6`).
4. `Local0 >= Local1` is true, so `Local0` becomes `Local1 - 1` = `3253` (0.01 Wh below current charge).
5. `_BTP` writes `3253` to `HT0L` / `HT0H`.
6. Once charge drops from `3254` to `3253`, the EC fires `_Q58` every 500 ms and `GPIO 0` wakeups until reset.

When charging, `Local2 & 2` runs `Local0 += Local3` (`Local1 + 1`), so there is no underflow and no alarm storm on AC.

## 4. Why the fix works

Writing `0` to `/sys/class/power_supply/BAT0/alarm` runs `BAT0._BTP(0)`:

```asl
Else
{
    HT0L = Zero
    HT0H = Zero
}
```

Zeroing `HT0L` and `HT0H` stops the `_Q58` / `GPIO 0` storm. The missing `Release (LFCM)` in this branch is harmless on Linux because ACPICA's `acpi_ex_release_all_mutexes()` cleans up on return.

### Why both udev and systemd-sleep are needed

`acpi_battery_init_alarm()` resets `BAT0/alarm` back to 10% (`~5588000`) on:
1. Boot (`add` uevent)
2. Battery info change (`Notify(BAT0, 0x81)`, e.g. AC plug/unplug)
3. Resume from suspend

So:
- `/etc/udev/rules.d/99-lenovo-bat-alarm.rules` handles boot and AC/battery events.
- `/usr/lib/systemd/system-sleep/lenovo-bat-alarm` clears it before suspend (`pre`) and after resume (`post`).

## 5. What didn't work

- **`acpi.ec_no_wakeup=1` alone**: Stops the `IRQ 9` (`gpe03`) loop, but the EC still wakes the laptop 2–3 s into S0i3 via `IRQ 7` (`AMDI0030:00` `GPIO 0`).
- **`acpi.ec_no_wakeup=1` + `gpiolib_acpi.ignore_wake=AMDI0030:00@0`**: Keeps the laptop asleep, but breaks power button and lid-open wake because `GPIO 0` in `SSDT23` handles both `PWRB` and `LID0` — leaving it unable to wake from S0i3.
- **`SSDT3` (`ACPI000E` / `ACDC`) override** (removing `\_GPE._E18` and reverting `_GCP` `0xB7` → `0xA7`, suggested on Lenovo forums for `SUCN18WW`): Loaded cleanly (`caps = 0xA7`) but did not stop the `_Q58` storm or `s2idle` loop. Also risky if applied naively because all 26 Lenovo SSDTs share `LENOVO` / `CB-01` rev 1.

## 6. Verification

| Metric | Before | After (`BAT0/alarm = 0`) |
|---|---|---|
| Sleep duration tested | 3h 19m (overnight) / 5m 14s | 68.4 s (battery) & 21m 25s (AC) |
| `Timekeeping suspended` | `0.000 s` | `68.406 s` / `1,281.125 s` |
| `last_hw_sleep` (S0i3) | `0 µs` (0%) | `66,295,013 µs` (96.9%) / `1,279,091,613 µs` (99.84%) |
| `amd_pmc` warning | `Last suspend didn't reach deepest state` | None |
| `systemd-journald` watchdog | Crashed (`SIGABRT`) on >3 min sleeps | Healthy |
| Wake via power button / lid | Broken when masking `GPIO 0` | Works |
| Secure Boot | Enabled | Enabled |
