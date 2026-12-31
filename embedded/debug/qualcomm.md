# Boot Flow

Device USB modes (`lsusb`):

USB ID = `VID:PID`. VID = vendor (`05c6` = Qualcomm). **PID = current mode** (`9008` = EDL, `900e` = crash dump).

| Mode | USB ID | What to do |
| --- | --- | --- |
| EDL | `05c6:9008` | Flash with `pcat`/`qdl` (VIP on secure devices) |
| Crash dump | `05c6:900e` | Check that `pcat -devices` shows `CRASHED`, then collect a ramdump with `pcat -PLUGIN CC` |

```text
STAGE                    FIRST LOG LINE                            RESPONSIBILITY

stage 1: PBL                                       
   |
   v
stage 2: XBL loader      Format: Log Type                          Initialize basic hardware like: PMIC, CLOCK, DDR, UFS... 
   |
   v
stage 3: UEFI            UEFI Start                                Run small OS to control logic before booting next
   |
   v
stage 4: ABL             Loader Build Info                         Run as application in UEFI for verification, choosing boot mode
   |
   v
stage 5: kernel          Linux version                             Boot kernel, mount ramdisk, initialize init process
   |
   v
stage 6: Android         init: Overriding previous property        Init process load modules for first stage (important) like PMIC, UFS, DDR...
   |                                                               Mount Android partition
   |                                                               load modules for second stage
   |
   v
boot done                sys.boot_completed=1 (adb getprop)        -
```


## 2. Files of each boot stage

Each section lists the binary of that stage first, then the files this stage loads.

Purpose is noted only for files that change per board or product. `-` = Qualcomm file reused as is (only signed with the OEM key).

### 2.1. XBL Loader (12 files)

`xbl_s.melf` is loaded by PBL. XBL Loader then loads the other files (order of the XBL log).

| File | Partition | Name in log | Purpose | Note |
| --- | --- | --- | --- | --- |
| `xbl_s.melf` | `xbl_a` | (loaded by PBL) | - | - |
| `multi_image.mbn` | `multiimgoem_a` | OEM_MISC | - | - |
| `xbl_config.elf` | `xbl_config_a` | XBL Config | Early-boot device tree (`platform.dtb`: PMIC, GPIO, UFS, charger; `pre_ddr-soc.dtb`)table. | **Incorrect config (DT) to initialize HW** |
| `shrm.elf` | `shrm_a` | SHRM | - | - |
| `qcm4490_idp_montague_cdt.bin` | `cdt` | CDT | Board identity (platform ID, version, subtype): XBL uses it to pick the matching DTB in `xbl_config`. | **Incorrect platform ID, version, subtype** |
| `XblRamdump.elf` | `xbl_ramdump_a` | RamDump (0 bytes on normal boot) | - | - |
| `aop_devcfg.mbn` | `aop_config_a` | AOP Config | - | - |
| `aop.mbn` | `aop_a` | AOP | - | - |
| `cpucp.elf` | `cpucp_a` | CPUCPFW | - | - |
| `devcfg.mbn` | `devcfg_a` | QSEE Dev Config | Gives each I2C/SPI/UART controller and its GPIOs to Linux, TZ or DSP. Changes when the board adds or reworks a bus. | **Driver probe failed due to missing permission** |
| `tz.mbn` | `tz_a` | QSEE | - | - |
| `hypvm.mbn` | `hyp_a` | QHEE | - | - |

### 2.2. XBL Core / UEFI (7 files)

`uefi.elf` is loaded by XBL Loader (`APPSBL` in the XBL log). UEFI then loads the TAs into QSEE and starts `abl.elf`.

| File | Partition | Purpose | Note |
| --- | --- | --- | --- |
| `uefi.elf` | `uefi_a` | - | - |
| `imagefv.elf` | `imagefv_a` | Boot logo and battery/charging images | Change only logo |
| `uefi_sec.mbn` | `uefisecapp_a` | - | - |
| `featenabler.mbn` | `featenabler_a` | - | - |
| `storsec.mbn` | `storsec` | - | - |
| `keymint.mbn` | `keymaster_a` | - | - |
| `qupv3fw.elf` | `qupfw_a` | - | - |

### 2.3. ABL (3 files)

`abl.elf` is started by UEFI (`LinuxLoader`). It uses `vbmeta` and `vbmeta_system` to verify the images, loads the kernel stage files (2.4), builds the kernel cmdline and starts the kernel (`VerifiedBoot.c`, `Load Image ...` lines in the log).

| File | Partition | Purpose | Note |
| --- | --- | --- | --- |
| `abl.elf` | `abl_a` | Choose boot mode: Normal, Fastboot, Recovery<br>Verified boot (AVB)<br>Load DTB/DTBO<br>Create kernel cmd | Customize when want to modify original logic:<br>- Select DTB/DTBO for OneOS<br>- Add new kernel cmd |
| `vbmeta.img` | `vbmeta_a` | AVB hashes/signature to authenticate the Android images | **AVB verification failure (Block boot)** |
| `vbmeta_system.img` | `vbmeta_system_a` | AVB hashtree of `system`, `system_ext`, `product` (chained from `vbmeta`) | Flash from the same build as `super.img` |

### 2.4. Kernel (4 files)

ABL loads and verifies these files, but their content is the kernel stage: kernel image, DTB/DTBO, ramdisk. Check the final cmdline with `cat /proc/cmdline`.

| File | Partition | Purpose | Note |
| --- | --- | --- | --- |
| `boot.img` | `boot_a` | Kernel (GKI) + generic ramdisk (first-stage `/init`) | Do not modify: GKI image from Google |
| `vendor_boot.img` | `vendor_boot_a` | Vendor ramdisk (first-stage modules `.ko`, `modules.load`, first-stage fstab), DTB, vendor cmdline + bootconfig | **Kernel panic** |
| `dtbo.img` | `dtbo_a` | Device tree overlays, merged by ABL with the DTB of `vendor_boot` | **Incorrect or missing device tree** |
| `recovery.img` | `recovery_a` | Recovery mode: recovery ramdisk only, used with the kernel of `boot.img` | - |

### 2.5. Android (9 files)

First-stage init (from the ramdisk) loads the first-stage modules, verifies and mounts the partitions in `super`, then starts second-stage init. Second-stage init mounts the other partitions of `fstab.default` and loads the `vendor_dlkm` modules.

| File | Partition | Purpose | Note |
| --- | --- | --- | --- |
| `super.img` | `super` | Dynamic partitions: `system`, `system_ext`, `product`, `vendor`, `odm`, `vendor_dlkm`, `system_dlkm` | Customize AOSP |
| `metadata.img` | `metadata` | - | - |
| - | `userdata` | - | - |
| - | `misc` | - | - |
| `persist.img` | `persist` | `/mnt/vendor/persist`: per-device calibration and IDs (sensors, Wi-Fi/BT) | Do not flash on a calibrated device: data is lost |
| `NON-HLOS.bin` | `modem_a` | - | - |
| `BTFM.bin` | `bluetooth_a` | - | - |
| `dspso.bin` | `dsp_a` | - | - |
| `vm-bootsys.img` | `vm-bootsys_a` | - | - |

## 3. Datalogic "One OS"

One firmware for all products. `*` = Datalogic customization.

```text
 PBL
  |
 XBL       cdt: m15_cdt.bin, same for all products (does not tell products apart)
  |
 UEFI    * self-detect: read panel ID (DSI) -> UEFI variable
  |
 ABL     * board ID GPIOs   -> product (M15, Vega...), modem, hw_rev
         * factory data     -> panel, touch, keyboard... (updated by self-detect)
         * pick DTB/DTBO + add cmdline params
  |
 Kernel    probe drivers from DT, read cmdline params
  |
 Android   androidboot.* -> ro.boot.* -> matching HALs
```


# DEBUG

## 1. Find where the boot stops

Read the UART log first (`minicom -D /dev/ttyUSB0 -b 115200 -C uart.log`): the last stage that printed is the one that failed (first log line of each stage: section 1). Without UART, use the USB mode and what the screen shows. A missing feature (display, touch, USB) is a symptom, not the root cause.

| Symptom | Suspect stage | Go to |
| --- | --- | --- |
| USB `05c6:9008` (EDL), no UART | PBL: XBL missing, corrupted or signed with the wrong key | Reflash, check the signature |
| USB `05c6:900e` (crash dump), even for a few seconds before `9008` | XBL, UEFI, ABL or kernel crashed | 2, then 3 |
| Stops in **fastboot** | ABL: AVB failed, no matching DTB, slot retry count `0` | 3.3 |
| Goes to **recovery** | init: `/metadata` key missing, RescueParty | 3.5 |
| Loops on the logo, never reaches the launcher | Second-stage init or framework | 3.5 |
| Boots, but display, touch or USB is missing | Driver, HAL or device tree | 3.5 |

```bash
# Watch the USB mode changes live (a 900e can last only a few seconds)
journalctl -kf | grep -E 'idProduct|USB disconnect'
# Afterwards: history of the last hour
journalctl -k --since "1 hour ago" | grep -E 'New USB device found|USB disconnect'
```

## 2. Collect a crash dump (USB `05c6:900e`)

The dump is a raw copy of RAM and on-chip memories (`.BIN` files), not a text log. Section 3 shows how to get text out of it.

```bash
pcat -devices                                   # DEVICE STATE must be CRASHED
DUMPDIR=/opt/Qualcomm/PCAT/AddOns/CrashCollection/MemoryDumps
pcat -PLUGIN CC -DEVICE <serial> -DUMPDIR "$DUMPDIR" -RESET TRUE
cd "$DUMPDIR/<serial>"                          # some PCAT versions add a subfolder (8K/)
cat dump_info.txt                               # region -> file name -> RAM address
```

Files used in section 3:

| File | Content |
| --- | --- |
| `CD_BTDDR.BIN` | XBL log, DDR part (ring buffer). Holds the XBL error line |
| `CD_BTIMM.BIN` | XBL log, IMEM part: from `SBL1, Start`, before DDR is up (ring buffer) |
| `DDRCS0_0.BIN` | First 2 GB of DDR, starts at `0x80000000` (`load.cmm`, `dump_info.txt`) |
| `DDRCS1_0.BIN`, `DDRCS2_*.BIN` | Rest of the DDR (kernel memory) |

A RAM address `A` inside `DDRCS0_0.BIN` is at file offset `A - 0x80000000`. Log addresses come from `chip_code/BOOT.MXF.2.0/boot_images/boot/QcomPkg/SocPkg/Clarence/Common/uefiplat.cfg`.

## 3. Read the log of each stage

All commands run in the dump folder. Start with 3.0: it tells which stage crashed.

### 3.0. Which stage crashed?

```bash
# UEFI "Log Buffer": 0xA7605000, size 0x8000 -> offset 0x27605000. Written from UEFI on.
dd if=DDRCS0_0.BIN bs=4096 skip=$((0x27605000/4096)) count=$((0x8000/4096)) status=none | strings > uefi_log.txt
wc -l uefi_log.txt
tail -5 uefi_log.txt
```

| Result | Crashed in | Read |
| --- | --- | --- |
| 0 lines | XBL Loader | 3.1 |
| Text, ends before `Shutting Down UEFI Boot Services` | UEFI or ABL | 3.2 / 3.3 |
| Ends with `Shutting Down UEFI Boot Services` | Kernel | 3.4 |

### 3.1. XBL Loader

```bash
strings CD_BTDDR.BIN | grep -nE 'Error code|ASSERT|DDR_ABORT'           # the error line
strings CD_BTDDR.BIN | grep -E '^B -' | sort -n -k3 | uniq | tail -20  # last 20 events before the crash
strings CD_BTIMM.BIN | grep -E '^B -' | sort -n -k3 | uniq | head -40  # early XBL (before DDR)
strings CD_BTDDR.BIN | grep -E 'Image Load|Image Loaded'               # which images were loaded
```

- Both files are ring buffers: the end of the file is not the end of the boot. Always sort the `B` lines (time since boot, µs). `D` lines are durations, do not sort them with the `B` lines.
- The last `Image Load, Start` before the error is the image that failed.
- Decode the error code with 4.

### 3.2. UEFI

```bash
grep -nE 'ERROR|ASSERT|Failed|EXCEPTION' uefi_log.txt                   # error lines
grep -nE 'UEFI Start|UEFI Ver|Loader Build Info' uefi_log.txt           # UEFI started, ABL started
```

`Loader Build Info` missing: UEFI did not start ABL. Present: go to 3.3.

### 3.3. ABL

From the dump (`uefi_log.txt`, ABL writes to the same buffer) or from the device in fastboot:

```bash
grep -nE 'Load Image|Loading Image|Verif|AVB|dtb|Cmdline|ERROR' uefi_log.txt

fastboot getvar all 2>&1 | grep -E 'current-slot|slot-retry-count|slot-successful|unlocked|secure'
```

- `Load Image <partition>` lines: the images ABL read. The last one before the error is the suspect.
- AVB failure on a locked device: `boot`/`vendor_boot`/`dtbo`/`vbmeta` not from the same build.

### 3.4. Kernel

The kernel log (printk buffer) is in DDR. Quick check: the message text is stored as plain strings.

```bash
strings -n 8 DDRCS*.BIN | grep -m 40 -E 'Kernel panic|Unable to handle|Internal error|BUG:|watchdog|Call trace|SError'
```

Full dmesg with call stacks: `linux-ramdump-parser-v2` (`ramparse.py`) with the `vmlinux` of the same build. Not set up on this PC yet.

### 3.5. Android (device boots far enough for adb)

```bash
adb shell cat /proc/cmdline                       # cmdline and androidboot.* given by ABL
adb shell dmesg | grep -iE 'fail|error|panic|deferred'
adb logcat -b all -d > logcat.txt
adb shell getprop ro.boot.bootreason; adb shell getprop sys.boot.reason
adb shell cat /sys/fs/pstore/console-ramoops*     # kernel log of the previous boot, if pstore is enabled
adb shell cat /sys/kernel/debug/devices_deferred  # drivers waiting for a supply/GPIO/clock
```
