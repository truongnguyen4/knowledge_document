# Power

## 0. Power delivery: PMIC → rail → regulator framework
Two consumers on two PMICs: the framework aggregates per rail, DT `xxx-supply` picks the rail, the rail's provider knows the PMIC and the path.
- TCA8418 on `L9A` (pm6450, via RPMh + SPMI): illustrative. Real case on tomcat: `pm6450_l21`.
- Camera on `pm8010m_l3` (pm8010m, PMIC on I2C bus 3): real on tomcat (`cam-sensor0-cam_vana`).
```
┌────────────────────────────────────────── SoC ───────────────────────────────────────────┐
│                                                                                          │
│  ┌────────────────────────── CPU AP: Linux kernel (software) ──────────────────────────┐ │
│  │                                                                                     │ │
│  │  ┌───────────────┐ [1] regulator_disable ┌───────── regulator framework ──────────┐ │ │
│  │  │ TCA8418 driver├──────────────────────>│ [2] aggregate PER RAIL                 │ │ │
│  │  └──┬──────────┬─┘     or set_load()     │ rail L9A        : TCA8418 + ...        │ │ │
│  │     │          ^   ┌────────────────┐[1] │ rail pm8010m_l3 : camera + ...         │ │ │
│  │     │          │   │ camera driver  ├───>│                                        │ │ │
│  │     │          │   └────────────────┘    └────────┬─────────────────────┬─────────┘ │ │
│  │     │          │                                  │ [3]                 │ [3]       │ │
│  │     │          │                                  v                     v           │ │
│  │     │ I2C      │ IRQ                     ┌──────────────────┐  ┌──────────────────┐ │ │
│  │     │          │                         │ rpmh-regulator   │  │ pm8010m-reg      │ │ │
│  │     │          │                         └────────┬─────────┘  └────────┬─────────┘ │ │
│  │     │          │                                  │                     │           │ │
│  └─────┼──────────┼──────────────────────────────────┼─────────────────────┼───────────┘ │
│        v          │                                  v [4] vote            v [4] I2C     │
│   ┌──────────┐  ┌─┴─────────┐               ┌──────────────────┐  ┌──────────────────┐   │
│   │ I2C ctrl │  │ TLMM GPIO │               │ RPMh / AOSS [5]  │  │ I2C ctrl i2c-3   │   │
│   └────┬─────┘  └─┬─────────┘               └────────┬─────────┘  └────────┬─────────┘   │
│        │          ^                                  │                     │             │
│        │          │                                  v                     │             │
│        │          │                         ┌──────────────────┐           │             │
│        │          │                         │ SPMI arbiter     │           │             │
│        │          │                         └────────┬─────────┘           │             │
│        │          │                                  │                     │             │
│        │          │                                  │                     │             │
└────────┼──────────┼──────────────────────────────────┼─────────────────────┼─────────────┘
         │          │                                  │ [6] SPMI            │ [6] I2C bus 3
         │          │                                  v                     v
         │          │                         ┌───── pm6450 ─────┐  ┌──── pm8010m ─────┐
         │          │                         │ [7] LDO L9A      │  │ [7] LDO L3       │
         │          │                         │ on/off, LPM/HPM  │  │ on/off           │
         │          │                         └────────┬─────────┘  └────────┬─────────┘
         │ SCL/SDA  │ INT                              │                     │ rail L3 2.8V
         │          │                                  │ rail L9A 1.8V       v
         v          │                                  │            ┌──────────────────┐
    ┌────┴──────────┴───────┐                          │            │ camera      VANA │
    │ TCA8418           VCC ┤<─────────────────────────┘            └──────────────────┘
    └───────────────────────┘
```

## 1. Power subsystem map in sysfs / debugfs
Example device: tomcat (Memor 17, platform `parrot`, kernel 5.10, userdebug, root).

| Branch | Path | Tells |
| --- | --- | --- |
| PMIC (hardware) | `/sys/bus/spmi/devices/` | Which PMICs are on the board, at which SID |
| Regulator drivers | `/sys/bus/platform/drivers/` | Who is the provider |
| Each regulator | `/sys/class/regulator/regulator.N/` | State, voltage, user count, mode of each rail |
| Rails + consumers | `/sys/kernel/debug/regulator/regulator_summary` | Tree "rail → consumer" with min/max and load |
| Battery, charger | `/sys/class/power_supply/` | Battery, charger, fuel gauge |
| System suspend | `/sys/power/`, `debug/suspend_stats` | Does suspend succeed |
| Wakeup, runtime PM | `/sys/class/wakeup/`, `<device>/power/` | Who wakes the system, who blocks suspend |
| SoC sleep (Qualcomm) | `debug/qcom_sleep_stats/` | Does the SoC really reach deep sleep |
| Thermal | `/sys/class/thermal/` | Temperatures, cooling devices |
| Clock | `debug/clk/clk_summary` | Which clocks are on, at which rate |

## 2. Clock
### 2.1 Concept
A clock is a steady square wave. Digital logic moves one step on each clock edge: no clock, no work.

```
  _   _   _   _   _
_| |_| |_| |_| |_| |_     each edge = transistors switch = energy spent
```

#### Clock tree
One root, many branches. Each node type changes the clock in one way:

| Node | Does | Output vs parent |
| --- | --- | --- |
| XO (crystal oscillator) | Root reference, sits with the PMIC | Fixed, set by the crystal |
| PLL | Multiplies | Higher (the only way to go faster than the parent) |
| Mux | Picks one parent | Same as the chosen parent |
| Divider | Divides | Lower or equal |
| Gate | On/off switch | Same, or nothing |

Example on tomcat (`clk_summary`):
```
crystal ── XO  xo_board 76.8 MHz   (PMIC, fixed)
             ├── rf_clk1      76.8 MHz ──> RF / WLAN          (PMIC clock output)
             ├── ln_bb_clk3   19.2 MHz ──> external chip      (PMIC clock output)
             └── bi_tcxo      19.2 MHz ──> SoC clock controllers
                   ├── GCC ── divider ── gate ──> I2C / UART
                   ├── cam_cc ── PLL ── divider ── gate ──> cam_cc_mclk0 24 MHz ──> camera sensor
                   └── CPU PLL ──> CPU   (rate set by cpufreq)

sleep_clk 32.768 kHz  (PMIC, never off) ──> AOSS, RTC, wake detection
```

Key rules:
- **XO frequency never changes.** Nobody asks XO for a frequency, only for XO to be **on or off**.
- **Sleep clock (32 kHz)** keeps the always-on logic alive when XO is off. They only keep state (retention, DDR self-refresh).

### 2.2 How modules request clocks
- A driver turns on its own clock; the framework counts the users of each clock.
- Turning on a clock also turns on all its parents up to XO. A parent turns off only when nobody uses it.
- External chips get their clock over a wire from the SoC or the PMIC.

### 2.3 How clocks affect battery life
Main case: a clock left on keeps XO on, so the SoC cannot sleep deep.

#### Cause
A driver keeps its clock vote during suspend:
- no `clk_disable_unprepare()` in `suspend`, or an error path that skips it (unbalanced count);
- an external chip's CLK_REQ stuck high, or not wired, so the PMIC clock output stays on;
- a firmware/subsystem vote (modem, ADSP) that never drops.

```
camera driver: no clk_disable_unprepare() in suspend
   │
cam_cc_mclk0                 enable_count = 1      (one leaf still on)
   │
cam_cc PLL ── bi_tcxo ── XO  kept on               (whole parent chain)
   │
AOSS: XO still voted         no XO shutdown, no CX collapse
   │
SoC stuck in shallow sleep   CPU off, but XO + CX + some rails in HPM stay up
```

#### Symptom
From the outside the device looks asleep: screen off, `suspend_stats` shows success. But:
- `qcom_sleep_stats` `aosd` / `cxsd` **Count does not increase**, or Accumulated Duration is far below the time spent in suspend.
- `clk/debug_suspend` (or `clk_summary` taken in suspend) lists a leaf clock still enabled.
- A current meter shows suspend current **a few mA above target**.

#### Result
- The XO oscillator alone costs only ~hundreds µA to ~1 mA.
- The real cost is the blocked deep sleep: a few mA at platform level (order of magnitude; measure on the board).

Battery cost for a 300 mAh watch asleep ~20 h/day:

| Extra current | Lost per day |
| --- | --- |
| 0.5 mA | ~3% |
| 2 mA | ~13% |
| 5 mA | ~33% |

What matters is **how long** XO stays on. XO on for short bursts (BT sync, sensor batch) is normal. XO on all night is a bug.

## 3. Suspend / resume
Scope: kernel system suspend (software). SoC sleep levels: later (§3.5).

### 3.1 Conditions for starting suspend
1. Android: no wakelock held.
2. Kernel: no wakeup source active (e.g. USB cable: `a600000.ssusb`).
3. No new wakeup event since `wakeup_count` was read → system_suspend writes `mem` to `/sys/power/state`.

Blocked here → no `PM: suspend entry`, counters unchanged. Tomcat: `s2idle`.

#### 3.1.1 Android wakelock
- A request (tag, uid, token): app → PowerManagerService → system_suspend (userspace daemon, counts them, triggers suspend). Kernel does not know them.
- Screen on = PowerManagerService holds `PowerManagerService.Display`; ambient = `DOZE_WAKE_LOCK` while drawing.
- Framework often holds one for the app (audio, jobs, alarms).

#### 3.1.2 Kernel wakeup source (and wake IRQ)
| | Wakeup source | Wake IRQ |
| --- | --- | --- |
| Does | Keeps the system awake / blocks or aborts suspend | Wakes the system from sleep |
| API | `device_init_wakeup(dev, true)` in probe (source named after the device)<br>`pm_stay_awake()` / `pm_relax()`<br>`pm_wakeup_event(dev, ms)`: auto release after ms | `enable_irq_wake(irq)` in suspend<br>`disable_irq_wake(irq)` in resume |

Pattern for an IRQ whose event must reach userspace (`drivers/input/keyboard/gpio_keys.c`):
```
IRQ -> pm_stay_awake() -> work reports the event (input_report_key) -> pm_relax()
```

### 3.2 Kernel suspend steps
1. **freeze**: freeze user processes and kernel threads.
2. **prepare**: drivers' `->prepare()`.
3. **suspend**: drivers' `->suspend()` (release regulator / clock, enable wake IRQ).
4. **suspend_late**: later driver steps (bus controllers: I2C, SPI).
5. **suspend_noirq**: device IRQs off, last driver steps (power domains).

(asleep)

6. **resume_noirq**: drivers restore, IRQs still off.
7. **resume_early**: early driver restore.
8. **resume**: drivers' `->resume()`, then tasks are thawed.

### 3.3 Driver callbacks
```c
static SIMPLE_DEV_PM_OPS(tca8418_pm_ops, tca8418_suspend, tca8418_resume);
static struct i2c_driver tca8418_driver = {
    .driver = { .name = "tca8418", .pm = &tca8418_pm_ops },
};
```
| Callbacks | Macro |
| --- | --- |
| `->prepare()` / `->complete()` | - |
| `->suspend()` / `->resume()` | `SIMPLE_DEV_PM_OPS` |
| `->suspend_late()` / `->resume_early()` | `SET_LATE_SYSTEM_SLEEP_PM_OPS` |
| `->suspend_noirq()` / `->resume_noirq()` | `SET_NOIRQ_SYSTEM_SLEEP_PM_OPS` |

### 3.4 Debug
Suspend cannot be watched live: measure over a window, then compare.

- UART: shows the suspend log at level 7 (`echo 7 > /proc/sys/kernel/printk`), but stops logging completely while asleep.

| Source | Gives |
| --- | --- |
| `dumpsys batterystats` → `Time on battery screen off` | **Proof**: awake ratio = uptime / realtime (healthy: a few %) |
| `/sys/power/suspend_stats/` | Counters per step (since boot) + last 2 failures (`last_failed_dev/errno/step`) |
| `dmesg` | `PM: suspend entry/exit`, `Abort: Pending Wakeup Sources: X`, `Resume caused by IRQ N` (timestamps stop while asleep) |
| `/sys/kernel/wakeup_reasons/last_resume_reason`, `last_suspend_time` | Last wake / abort reason, last sleep time |
| `dumpsys batterystats --history` | Timeline: `-running` / `+running wake_reason=...` |
| `/sys/kernel/debug/wakeup_sources` | Per kernel source: who blocks / aborts |
| `dumpsys power`, `dumpsys suspend_control_internal` | Who holds Android wakelocks |
| `/proc/interrupts` (diff) | Which IRQ fires |
| `/sys/devices/.../power/` | `runtime_status`, `wakeup*` per device |

Log patterns (tomcat):
```
PM: suspend entry (s2idle)                     PM: suspend entry (s2idle)
Freezing ... done.                             Freezing of tasks aborted after 0.026 seconds
Resume caused by IRQ 249, pm8xxx_rtc_alarm     Abort: Pending Wakeup Sources: NETLINK
PM: suspend exit                               PM: suspend exit
      = success, woken by RTC alarm                  = failed at freeze (EBUSY)
```

### 3.5 SoC sleep (Qualcomm): later
(To be defined)
