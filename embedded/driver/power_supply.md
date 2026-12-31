# POWER SUPPLY subsystem
![power supply overview](resources/power_supply_overview.png)

- Each supply (battery, USB, charger, wireless...) is a `struct power_supply`, exported to `/sys/class/power_supply/<name>/`.
- The driver fills `power_supply_desc` (name, type, `properties[]`, callbacks) and calls `power_supply_register()`.
- The core creates the folder and **one file per property in `properties[]`**, and sends a `uevent` when the driver calls `power_supply_changed()`.
- vs LED: LED has a few fixed files with one callback each; power_supply lets the driver pick any subset of ~100 standard properties and serve them all from **one** `get_property()` switch. Names are fixed: no custom properties.
- Docs: `Documentation/power/power_supply_class.rst` (overview), `Documentation/ABI/testing/sysfs-class-power` (meaning + unit of every file).

## 1. Driver flow

### Register
```c
static enum power_supply_property bq27750_props[] = {
    POWER_SUPPLY_PROP_STATUS, POWER_SUPPLY_PROP_CAPACITY,
    POWER_SUPPLY_PROP_VOLTAGE_NOW, POWER_SUPPLY_PROP_TEMP, /* ... */
};

desc->name                   = "bq27750-0";                 /* folder name */
desc->type                   = POWER_SUPPLY_TYPE_BATTERY;
desc->properties             = bq27750_props;               /* which files exist */
desc->num_properties         = ARRAY_SIZE(bq27750_props);
desc->get_property           = bq27xxx_battery_get_property;  /* serves every read */
desc->external_power_changed = bq27xxx_external_power_changed; /* a supplier changed */
cfg.drv_data                 = di;

di->psy = power_supply_register_no_ws(dev, desc, &cfg);     /* _no_ws: no wakeup source */
```
- The core makes a child device of the I2C client: `.../i2c-2/2-0055/power_supply/bq27750-0/`; `/sys/class/power_supply/bq27750-0` is a symlink to it.
- Writable properties: add `.property_is_writeable()` (file mode becomes 0644) and `.set_property()`.

### Read the gauge periodically (polling)
- The gauge has no IRQ line and an I2C slave cannot push data → the driver **polls** with a `delayed_work` that re-arms itself.
- The work reads all registers into a **cache**; `get_property()` only returns cached values (no I2C on a sysfs read).

```c
/* probe */
INIT_DELAYED_WORK(&di->work, cache_update_work);
schedule_delayed_work(&di->work, 0);                       /* first read now */

static void cache_update_work(struct work_struct *w)
{
    struct bq27xxx_reg_cache tmp;
    read_registers_over_i2c(di, &tmp);                     /* SOC, V, I, flags... */

    mutex_lock(&di->data_access_lock);
    di->reg_cache = tmp;                                   /* get_property() reads this */
    mutex_unlock(&di->data_access_lock);

    if (changed_or_period_elapsed)
        power_supply_changed(di->psy);                     /* → uevent */

    schedule_delayed_work(&di->work, msecs_to_jiffies(POLL_MS));   /* re-arm */
}
```

```
time ──────────────────────────────────────────────────────────────────►
work:    [I2C read → cache]        [I2C read → cache]        [I2C read → cache]
              │  changed?               │                         │
              └─► power_supply_changed  │ no change               └─► ...
         |←────── POLL_MS ──────→|←────── POLL_MS ──────→|
sysfs:        cat capacity  cat temp          cat capacity
              └ from cache  └ from cache      └ from cache (no I2C)
```
- `external_power_changed()` (charger plugged/unplugged) cancels the wait and reads **now**.
- While the system is suspended the work does not run; it continues after resume.

| | Upstream `bq27xxx` | Datalogic `bq27750` |
|---|---|---|
| Poll period | 360 s (module param `poll_interval`) | 1 s (`REG_POLL_TIME`) |
| `power_supply_changed()` | Only when capacity / flags / status changed | Every ~1 s (`UEVENT_NOTIFICATION_PERIOD`), changed or not |
| I2C errors | Error code stored in the cache → reads return an error | > 40 errors in a row → stop charging, retry every 10 s |

### Expose to user space: sysfs
```
cat /sys/class/power_supply/bq27750-0/capacity
 └─ power_supply_show_property()            (core, power_supply_sysfs.c)
     └─ power_supply_get_property()
         └─ desc->get_property(psy, POWER_SUPPLY_PROP_CAPACITY, &val)   (driver)
             └─ val->intval = di->reg_cache.capacity                    (cache)
```
- Only properties listed in `properties[]` are visible (`power_supply_attr_is_visible()`).
- Units are fixed by the ABI: µV, µA, µAh, µW, temperature in 0.1 °C, capacity in %. Values in other units are driver bugs.
  - Example on soho: `constant_charge_voltage_max = 4200` (mV, should be 4200000 µV); `time_to_empty_now = 3932100` = 65535 min × 60 (the gauge's "not available" value, not filtered).
- `uevent` file: prints every property at once (same text as the uevent message).

### Notify user space: uevent
```
driver: power_supply_changed(psy)
 └─ psy->changed = true; pm_stay_awake();  schedule_work(&psy->changed_work)
     └─ power_supply_changed_work()                     (core, power_supply_core.c)
         ├─ external_power_changed() of every supply this one feeds (supplied_to)
         ├─ atomic_notifier_call_chain(PSY_EVENT_PROP_CHANGED)   → in-kernel listeners
         └─ kobject_uevent(KOBJ_CHANGE)
             └─ power_supply_uevent(): POWER_SUPPLY_NAME, TYPE + every property
                 └─ netlink → Health HAL: sees SUBSYSTEM=power_supply → re-reads sysfs (HealthLoop.cpp)
```
```
ACTION=change
SUBSYSTEM=power_supply
POWER_SUPPLY_NAME=bq27750-0
POWER_SUPPLY_STATUS=Charging
POWER_SUPPLY_CAPACITY=78
POWER_SUPPLY_VOLTAGE_NOW=4016000
...
```
- `pm_stay_awake()` keeps the system awake until the uevent is sent. With `power_supply_register_no_ws()` there is no wakeup source, so it does nothing.
- Vendor uevents (`kobject_uevent_env()` on another device, e.g. Datalogic `REASON=i2c_error` on the I2C client) have `SUBSYSTEM=i2c`: Health HAL ignores them, only a vendor service listening for them sees them.

| | sysfs | uevent |
|---|---|---|
| Direction | User space pulls | Kernel pushes |
| When | Any time, on read | When the driver calls `power_supply_changed()` |
| Content | One value per file | All properties in one message |
| Use | Read current value, debug | "Something changed, read again" |

## 2. User space commands

| Command | Purpose |
|---------|---------|
| `ls /sys/class/power_supply/` | All supplies (battery, usb, vendor ones) |
| `cat /sys/class/power_supply/<name>/uevent` | Every property of one supply at once |
| `cat /sys/class/power_supply/<name>/type` | `Battery`, `USB`, `Mains`, `Wireless`... |
| `readlink -f /sys/class/power_supply/<name>` | Real device path → parent device / driver |
| `dumpsys battery` | Values Android uses (compare with sysfs to find which supply it reads) |
| `dumpsys battery unplug` / `set level 50` / `reset` | Fake values in the framework only (driver not involved) |

## 3. Vendor attributes
- The property list is fixed → extra data needs normal sysfs attributes:
  - Battery info: `psy_cfg.attr_grp`, same folder as the standard files.
  - Chip / debug controls: driver `.dev_groups` on the parent device, or debugfs.
- Datalogic: 32 `DEVICE_ATTR`s via `sysfs_create_group()` on the I2C device `2-0055/`, never removed in `remove()`.
