# Interrupt

## 1. Overview
- An interrupt is a hardware signal that makes the CPU pause the current task and run a handler.
- Only the CPU receiving the interrupt is paused, other CPUs keep running.
- A driver can handle an interrupt in two ways:
    + **Hard IRQ handler**: runs immediately in interrupt context, local interrupts are disabled → must be short, **cannot sleep**.
    + **Threaded IRQ handler**: runs later in a kernel thread `irq/<virq>-<name>` → **can sleep** (I2C/SPI transfer, mutex).
    => Need to sleep (wait for bus, lock) → threaded IRQ is **required**. Long work → threaded IRQ is preferred.

| | Hard IRQ | Threaded IRQ |
| --- | --- | --- |
| Context | Interrupt context (not a task) | Kernel thread (real task, SCHED_FIFO) |
| Sleep | No | Yes |
| CPU | Interrupted task waits until handler returns | CPU returns to interrupted task right after waking the thread |
| Typical work | Read/clear SoC registers (MMIO) | Talk to external chip over I2C/SPI, report input event |

- The IRQ thread is created **once** at registration, sleeps, is woken up on each interrupt, and is destroyed by `free_irq()`.
- Why hard IRQ cannot sleep: it has no task context to save and resume, and the wake-up event (e.g. I2C done interrupt) cannot arrive while local interrupts are disabled.

## 2. Driver does not touch the interrupt pin
- Device tree describes the physical pin: `interrupt-parent = <&tlmm>; interrupts = <7 0>;` → **hwirq** 7 on TLMM.
- IRQ subsystem maps hwirq → **virq** (Linux IRQ number) via the controller's `irq_domain`.
- Bus core gives the virq to the driver: `client->irq` (I2C), `platform_get_irq()` (platform), `gpiod_to_irq()` (GPIO).
- Driver only uses the virq. Pin registers (mask, trigger type, wake) are handled by the interrupt controller driver (`pinctrl-msm.c` for TLMM).
- `interrupts` (→ IRQ number) and `xxx-gpios` (→ GPIO number) can point to the same pin: IRQ to receive interrupts, GPIO to read/drive the pin level.

## 3. Register an interrupt
```c
devm_request_threaded_irq(dev,                           // lifetime: auto free on remove / probe fail
                          irq,                           // virq
                          NULL,                          // hard handler (NULL = none)
                          thread_fn,                     // threaded handler
                          IRQF_TRIGGER_FALLING | IRQF_ONESHOT,
                          "tca8418_int_det",             // name in /proc/interrupts
                          data);                         // dev_id → passed back to handler
```

| API | Use when |
| --- | --- |
| `request_irq()` | Hard handler only, short work, no sleep |
| `request_threaded_irq()` | Need to sleep (I2C/SPI) |
| `request_any_context_irq()` | Kernel picks hard or threaded, depending on the parent controller (e.g. IRQ from an I2C GPIO expander must be threaded) |
| `devm_*` variants | Default choice: IRQ is freed automatically |

- Common flags:
    + `IRQF_TRIGGER_*`: RISING / FALLING / HIGH / LOW. If not set, the type from device tree is used.
    + `IRQF_ONESHOT`: keep the IRQ masked until the thread finishes. **Required** when the hard handler is `NULL`.
    + `IRQF_SHARED`: several devices on one IRQ line (each needs a different `dev_id`).
- Handler return values: `IRQ_HANDLED`, `IRQ_NONE` (not mine), `IRQ_WAKE_THREAD` (hard handler wakes the thread).

## 4. Trigger type: edge vs level
![Edge vs level](resources/edge_vs_level.svg)

- **Edge**: "something just happened". Use when each signal change is an event: buttons wired to GPIO (both edges = press / release), chips that send a short pulse.
- **Level**: "something is still pending". Use when the chip holds INT until the driver clears its status: most I2C/SPI chips (touch, PMIC, sensor, keypad).
- INT pin is usually active-low → catch **falling** edge or **level low**, never rising (rising = already cleared).
- **Level → must clear the interrupt on the chip** (over I2C/SPI, e.g. write `INT_STAT`) so the chip releases INT. Otherwise the IRQ fires again and again (interrupt storm).
- Check the datasheet for the INT pin type and how to clear it.

## 5. Interrupt handling flow (TCA driver example)
![Interrupt Handling Flow](resources/tca_interrupt_flow.png)

## 6. Defer work out of the handler
| Mechanism | Runs | Context | Sleep | Use for |
| --- | --- | --- | --- | --- |
| Threaded IRQ | Right after the interrupt | IRQ thread (RT) | Yes | Read the chip over I2C/SPI |
| `work_struct` | As soon as possible | kworker (normal task) | Yes | Need to sleep but called from atomic context (timer, hard IRQ, spinlock) |
| `delayed_work` | After X ms | kworker (= timer + work) | Yes | Debounce, delayed enable, retry |
| `timer_list` | After X ms | Softirq | **No** | Small timed action: set a flag, report input event |

- Choose by **"does the work need to sleep?"**

### work_struct
```c
INIT_WORK(&data->work, work_fn);            // probe: bind the function (does not pick a queue)
schedule_work(&data->work);                 // → system_wq
queue_work(my_wq, &data->work);             // → own workqueue (alloc_workqueue)
cancel_work_sync(&data->work);              // remove: cancel / wait before freeing data

static void work_fn(struct work_struct *work)
{
    struct my_data *data = container_of(work, struct my_data, work);
}
```
- Workqueue are shared pools managed by the kernel.
- Queued while still pending → no-op → work function must handle **everything pending** (e.g. read FIFO until empty).
- Remove order: `disable_irq()` -> `cancel_work_sync()` -> free.

### delayed_work
```c
INIT_DELAYED_WORK(&data->dwork, dwork_fn);
schedule_delayed_work(&data->dwork, msecs_to_jiffies(ms));       // pending → keep old timer
mod_delayed_work(system_wq, &data->dwork, msecs_to_jiffies(ms)); // pending → restart timer
cancel_delayed_work_sync(&data->dwork);

static void dwork_fn(struct work_struct *work)
{
    struct my_data *data = container_of(work, struct my_data, dwork.work);  // or to_delayed_work()
}
```
- **Debounce** (`dl_gpio_keys`): each bounce edge → IRQ → `mod_delayed_work()` (restarts the timer) → work runs only once the pin is stable, then reads the GPIO level.


### timer_list
```c
timer_setup(&data->timer, timer_fn, 0);
mod_timer(&data->timer, jiffies + msecs_to_jiffies(ms));   // start or restart
del_timer_sync(&data->timer);                              // remove (never inside timer_fn)

static void timer_fn(struct timer_list *t)
{
    struct my_data *data = from_timer(data, t, timer);
}
```
- Runs in softirq → **no sleep**: no mutex, no I2C, no `msleep`.
- Resolution = jiffies (a few ms). Need µs precision → `hrtimer`.

## 7. Enable / disable
- `disable_irq()`: disable and **wait** for a running handler → deadlock if called inside its own handler. Use `disable_irq_nosync()` there.
- `enable_irq()` / `disable_irq()` are **nested**: disabled twice → must be enabled twice.
- `enable_irq_wake()` / `disable_irq_wake()`: allow the IRQ to wake the system from suspend. A registered IRQ does not wake the system by itself (see power management).

## DEBUG
```bash
cat /proc/interrupts                       # virq, count per CPU, controller, hwirq, trigger, name
ps -A | grep irq/                          # IRQ threads: irq/<virq>-<name>
ls /proc/irq/<virq>/                       # smp_affinity, spurious ...
cat /sys/kernel/debug/irq/irqs/<virq>      # domain hierarchy TLMM → PDC → GIC (needs debugfs)

# ftrace: see the order hard IRQ → thread → kworker
cd /sys/kernel/tracing
echo 1 > events/irq/irq_handler_entry/enable
echo 1 > events/irq/irq_handler_exit/enable
echo 1 > events/workqueue/workqueue_execute_start/enable
cat trace_pipe
```
- `BUG: sleeping function called from invalid context` → code sleeps in atomic / hard IRQ context (`CONFIG_DEBUG_ATOMIC_SLEEP`).
- `irq N: nobody cared` → handler keeps returning `IRQ_NONE`, kernel disables the IRQ.
