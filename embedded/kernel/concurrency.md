# Concurrency

## 1. Race condition
- **Shared data**: data accessed by ≥ 2 contexts (struct fields, lists, **chip registers**).
- **Race condition**: result depends on execution order.
- **Critical section**: code that touches shared data → only one context at a time.
- Sources of "at the same time":
    + **SMP**: real parallel on multiple CPUs.
    + **Interleaving** on one CPU: preemption, hard IRQ / softirq / timer, code that sleeps (I2C, `msleep`).
- Classic: `count++` = load / add / store. Same for **read-modify-write** of a chip register over I2C (read `REG_CFG` → modify bit → write).
- I2C core lock protects **one transfer**, not a read-then-write sequence → driver still needs its own lock.

## 2. Where races come from in a driver
- A driver is a set of **callbacks** called by other contexts. Each entry point = a potential "thread".

| Entry point | Context | Sleep |
| --- | --- | --- |
| sysfs / ioctl / read / write | user process (many at once) | Yes |
| Hard IRQ handler | interrupt | No |
| Threaded IRQ handler | `irq/xxx` thread | Yes |
| `work_struct` / `delayed_work` | kworker | Yes |
| `timer_list` | softirq | No |
| probe / remove | driver core | Yes |
| suspend / resume | PM core | Yes |
| Callbacks from other subsystems / modules | caller's context (check it!) | ? |
| `static` globals | shared by all device instances | - |

- Check for each data: **who accesses it? anyone writes? can they run at the same time?** → 3 × yes = protect it.

## 3. Protection tools

| Tool | Waiting | Usable in | Use for |
| --- | --- | --- | --- |
| `mutex` | **sleeps** | sleepable context only | long section, sleeps inside (I2C/SPI) |
| `spinlock` | **busy-wait** | anywhere | short section, no sleep inside |
| `atomic_t`, bitops | no lock | anywhere | one counter / one flag |
| `READ_ONCE` / `WRITE_ONCE` | no lock | anywhere | one plain variable, one writer |
| `completion`, `wait_queue` | sleeps | sleepable context | **ordering** ("A done → B runs") |
| `rw_semaphore`, RCU, seqlock, per-CPU | - | - | read-mostly / core kernel (know the names) |

- Quick choice:
```
One counter / flag                         → atomic_t / bitops
Sleeps inside (I2C, SPI, msleep)           → mutex
Shared with hard IRQ or timer              → spin_lock_irqsave
"Wait until A is done"                     → completion / reorder code
```
- Best option is often **no sharing**: one context owns the data, ordered workqueue, correct ordering of code.

### 3.1 Spinlock variants: choose by who shares the data

| Shared between | Use | Extra |
| --- | --- | --- |
| threads / process only | `spin_lock` | preemption off |
| thread ↔ softirq / timer | `spin_lock_bh` | + softirq off (local CPU) |
| thread ↔ hard IRQ, IRQs known enabled | `spin_lock_irq` | + IRQ off, unlock **always** re-enables |
| thread ↔ hard IRQ, unknown state | `spin_lock_irqsave` | + IRQ off, unlock **restores** old state |

- **Preemption off**: scheduler cannot force the task off the CPU (`preempt_count > 0`). IRQs still arrive, but return to the same task.
- **IRQ off** = local CPU only. Other CPUs still take IRQs. Pending IRQs are not lost (kept in GIC).
- Why IRQ off: avoid **same-CPU deadlock** (thread holds L → IRQ on same CPU spins on L forever).
- Holding a spinlock = **atomic context** (like hard IRQ) → never sleep: no mutex, I2C/SPI, `msleep`, `kmalloc(GFP_KERNEL)`, `copy_to_user`.
    + Why: waiters spin assuming the holder is running. A sleeping holder → waiters spin forever → deadlock, "scheduling while atomic".
- Nesting: mutex → mutex OK (fixed order), mutex → spinlock OK, **spinlock → mutex NOT OK**.

### 3.2 atomic / bitops / READ_ONCE
- `atomic_inc`, `atomic_dec_and_test`, `atomic_cmpxchg`; `refcount_t` for refcounts.
- `set_bit` / `clear_bit` / `test_and_set_bit` are atomic. `__set_bit` is **not** (only before others can access, e.g. probe).
- Atomic protects **one variable**, not a sequence:
    + `gpio_direction_output()` + `atomic_set(flag)` → GPIO and flag can mismatch.
    + `if (x == 0) x = 1;` is check-then-set → use `atomic_cmpxchg` / `test_and_set_bit`.

### 3.3 completion / wait_queue
- A lock prevents **interleaving**, not **order**.
- `completion`: wait for a one-time event.
```c
reinit_completion(&done);
start_transfer();
wait_for_completion_timeout(&done, HZ);   // sleep
/* IRQ handler */ complete(&done);
```
  e.g. `i2c-msm-geni.c`: driver waits on `gi2c->xfer`, QUP SE "transfer done" IRQ completes it.
- `wait_queue`: `wait_event_interruptible(wq, cond)` / `wake_up(&wq)` → e.g. blocking `read()`.

## 4. Lifetime races
- A lock protects concurrent access, **not object lifetime**.
- **Teardown order** (remove / unload): stop sources → wait running users → free.
```c
disable_irq(irq);            // or remove sysfs, set callback pointers to NULL
cancel_work_sync(&work);     // del_timer_sync(), cancel_delayed_work_sync()
kfree(data);
```
- `devm_` releases in **reverse order** of allocation → IRQ freed before memory.
- **The lock must outlive the data it protects**: never `memset` / free a struct whose lock someone may hold.
- **Check and use under the same lock** (TOCTOU): `if (p->initialized) p->send_event()` outside a lock is unsafe.
- Non-`_sync` cancel (`cancel_delayed_work`, `del_timer`) does not wait for a running callback.

## 5. Deadlock

| Type | Example |
| --- | --- |
| Recursive | A holds `lock`, calls B which also takes `lock` |
| ABBA | ctx1: A → B, ctx2: B → A |
| Spinlock vs IRQ | `spin_lock` (no `_irqsave`) on data shared with hard IRQ |
| Hold lock while waiting | hold `lock` → `cancel_work_sync` / `flush_work` / `disable_irq` / `free_irq`, while the work / handler needs `lock` |
| Sleep in atomic | mutex in hard IRQ / under spinlock |

- Rules: fixed lock order, short critical section, don't call unknown callbacks while holding a lock, don't wait for work / IRQ while holding a lock they need.

## 6. Real examples
- **TCA8418 (LA3)**
    + `tca8418_set_keypad_en()`: mutex around read-modify-write of `REG_CFG` (sysfs ↔ kworker). OK.
    + `clear_fifo` takes the mutex, `__key_fifo_read_work` does not → mutex is useless. `resume`: `enable_irq` before `clear_fifo` → wake key can be swallowed. Locks only work if **every** access takes them.
    + `remove`: `cancel_work_sync` before `disable_irq` → IRQ can re-queue the work.
- **dl_gpio_keys**: `bdata->lock` shared by hard ISR + timer → `spin_lock_irqsave`.
- **dl_keypad (vendor module)**: one `mutex` for the key path, but:
    + Hard ISR of dl_gpio_keys (`request_any_context_irq` on TLMM → hard IRQ) → `send_event` → `mutex_lock` → sleep in atomic.
    + sysfs re-init `memset`s the struct holding the mutex while TCA may hold it → UAF / corrupted lock.
    + `action_listeners` list modified from sysfs without lock while being iterated.
    + `remove`: free before `del_timer` / `destroy_workqueue`.
- Concurrency bugs are **probabilistic**: "never seen" ≠ "no bug".

## DEBUG
- Kernel config (test build):
    + `CONFIG_DEBUG_ATOMIC_SLEEP` → "BUG: sleeping function called from invalid context"
    + `CONFIG_PROVE_LOCKING` (lockdep) → "possible circular locking dependency", "possible recursive locking", "inconsistent lock state". Reports from observed lock order, **before** a real deadlock.
    + `CONFIG_DEBUG_SPINLOCK`, `CONFIG_DEBUG_MUTEXES`
- Runtime detectors:
    + "scheduling while atomic"
    + Hung task: "task ... blocked for more than 120 seconds" (stuck on mutex)
    + Soft / hard lockup: CPU spinning / IRQs off too long
- `echo w > /proc/sysrq-trigger` → dump blocked tasks; `cat /proc/<pid>/stack`.
