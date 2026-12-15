# Boot Flow

Each stage: **needs** → **what to watch** → **pass sign** → **failure signs**. File names are from the LA5 package for M15.

Device USB modes (`lsusb`):

USB ID = `VID:PID`. VID = vendor (`05c6` = Qualcomm). **PID = current mode** (`9008` = EDL, `900e` = crash dump).

| Mode | USB ID | What to do |
| --- | --- | --- |
| EDL | `05c6:9008` | Flash with `pcat`/`qdl` (VIP on secure devices) |
| Crash dump | `05c6:900e` | Check that `pcat -devices` shows `CRASHED`, then collect a ramdump with `pcat -PLUGIN CC` |

```text
STAGE                    FIRST LOG LINE                            PARTITIONS TO CHECK

stage 1: PBL             (prints nothing)                          xbl_a
   |
   v
stage 2: XBL loader      Format: Log Type                          xbl_config_a, shrm_a, aop_a, tz_a, hyp_a, uefi_a ...
   |
   v
stage 3: UEFI            UEFI Start                                uefi_a, factory, abl_a
   |
   v
stage 4: ABL             Loader Build Info                         abl_a, vbmeta_a, boot_a, dtbo_a, vendor_boot_a
   |
   v
stage 5: kernel          Linux version                             boot_a, vendor_boot_a, super
   |
   v
stage 6: Android         init: Overriding previous property        super, metadata, userdata
   |
   v
boot done                sys.boot_completed=1 (adb getprop)        -
```

### 1. PBL (ROM in the chip)

| Log line | Partition | File | If missing, check |
|---|---|---|---|
| `Format: Log Type` | `xbl_a` | `xbl_s.melf` | Image missing or signed with the wrong key, UART cable |

- PBL itself prints nothing. The first line comes from XBL.
- Pass: the UART log shows `Format: Log Type`.
- Fails: stuck at USB `05c6:9008` (EDL).

### 2. XBL loader (SBL1)

The XBL log does not print partition names. Use this table to map a log line to its partition (in load order):

| Log name | Partition | File | Role |
| --- | --- | --- | --- |
| `OEM_MISC` | `multiimgoem_a` | `multi_image.mbn` | OEM image metadata |
| `QTI_MISC` | `multiimgqti_a` | – | Always `0 Bytes` |
| `APDP` | `apdp` | – | Debug policy, always `0 Bytes` |
| `XBL Config` | `xbl_config_a` | `xbl_config_nebula_pda.elf` (M15) | Boot device tree, PMIC and DDR settings. No `Image Loaded` line |
| `SHRM` | `shrm_a` | `shrm.elf` | DDR init |
| `CDT` | `cdt` | `m15_cdt.bin` | Platform ID. Shared by all Datalogic devices, so it does **not** identify the board. No `Image Loaded` line |
| `DDR` | `ddr` | `zeros_5sectors.bin` | Saved DDR training data. No `Image Loaded` line |
| `RamDump` | `xbl_ramdump_a` | `XblRamdump.elf` | `0 Bytes` on a normal boot, loaded only after a crash (`900E`) |
| `AOP Config` | `aop_config_a` | `aop_devcfg.mbn` | Power management settings |
| `AOP` | `aop_a` | `aop.mbn` | Power management firmware |
| `CPUCPFW` | `cpucp_a` | `cpucp.elf` | CPU control firmware |
| `QSEE Dev Config` | `devcfg_a` | `devcfg_m15.mbn` | TZ settings, including I2C/SPI access rights (per device) |
| `QSEE` | `tz_a` | `tz.mbn` | TrustZone |
| `SEC` | `secdata` | – | Fuse data, always `0 Bytes` |
| `QHEE` | `hyp_a` | `hypvm.mbn` | Hypervisor |
| `APPSBL` | `uefi_a` | `uefi.elf` | UEFI, the next stage |
| – (not in the log) | `qupfw_a` | `qupv3fw.elf` | I2C/SPI/UART firmware |

- Watch: **PMIC/power**, **CDT**, DDR; all images from one BOOT/TZ/AOP build set, signed with the same key.
- Pass: `APPSBL - Image Loaded`, then `SBL1, End`, then `UEFI Start`.
- Fails: the log stops before `SBL1, End` → take the last `Image Load, Start` line and look up its partition above. A wrong CDT does not stop this stage; it shows up later as the wrong board.

```text
B -   6754865 - QSEE -  Image Load, Start                          <- reading tz_a
D -    107391 - QSEE -  Image Loaded, Delta - (4063776 Bytes)      <- done, size is close to tz.mbn
```

### 3. XBL core (UEFI)

Log lines in order:

| Log line | Part | Partition | If missing, check |
|---|---|---|---|
| `UEFI Start`, `Sec.efi` | UEFI core | `uefi_a` | `uefi.elf` |
| `RAM Installed` | DDR size | – | DDR init in stage 2 |
| `UEFI Ver`, `Build Info` | Build that is running | `uefi_a` | Old build date → the new `uefi.elf` was not flashed |
| `XBL FactoryData CRC OK!`, `DEVICE_ID` | Board identity | `factory` | `FactoryData_<device>.img`, or the Datalogic code is not in UEFI |
| `PM: Battery ID`, `PM: VBAT` | `PmicDxe` | `uefi_a` | PMIC I2C (`pm_core.c`), battery |
| `DisplayDxe: i2c_config_bias ...` | `DisplayDxe`, panel power | `uefi_a` | Panel I2C |
| `UsbConfigLib...`, `ConnectSts` | USB | `uefi_a` | USB, Type-C |
| `DisplayDxe: i2c_config_backlight ...` | `DisplayDxe`, backlight | `uefi_a` | Backlight I2C |
| `Platform : <device>` | Platform name | `uefi_a`, `factory` | `IDP` → board not identified |
| `ChargerLibTarget`, `bq27Z746` | Charger, battery gauge | `uefi_a`, `imagefv_a` | Datalogic charger code |
| `UEFI Total`, `OS Loader` | UEFI done, starts ABL | `abl_a` | `abl.elf` |
| – (not in the log) | Secure apps | `uefisecapp_a`, `keymaster_a` | `uefi_sec.mbn`, `keymint.mbn` |

- The FactoryData, `DisplayDxe`, `ChargerLibTarget` and `bq27Z746` lines are Datalogic code. If they are all missing, that code is not ported.
- Pass: `Platform` shows the real device name (not `IDP`), then `UEFI Total`.
- Fails: DXE assert/crash → `900E`; the charger lib can force a shutdown.

### 4. ABL

ABL prints the partition name. Log lines in order:

| Log line | Partition | File | If missing or failed, check |
| --- | --- | --- | --- |
| `Loader Build Info` | `abl_a` | `abl.elf` | Old build date → the new `abl.elf` was not flashed |
| `Fastboot=0, Recovery:0` | `misc` | – | `1` → fastboot or recovery was requested |
| `Loading Image recovery_a` | `recovery_a` | `recovery.img` | Only the header is read on a normal boot |
| `Active Slot _a is bootable, retry count 6` (not printed on every boot) | – | – | Retry count `0` → `fastboot set_active a` |
| `Booting Into Mission Mode` | – | – | Normal boot selected |
| `Load Image vbmeta_a`, `vbmeta_system_a` | `vbmeta_a`, `vbmeta_system_a` | `vbmeta.img`, `vbmeta_system.img` | AVB hashes and keys |
| `Load Image boot_a` | `boot_a` | `boot.img` | Kernel + generic ramdisk (`init`) |
| `Load Image dtbo_a` | `dtbo_a` | `dtbo.img` | Board device tree overlays |
| `Load Image vendor_boot_a` | `vendor_boot_a` | `vendor_boot.img` | Vendor ramdisk, first-stage modules, base DTB |
| `VB2: Authenticate complete! boot state is: orange` | – | – | AVB result (orange = unlocked, only warns) |
| `Apply Overlay total time` | `dtbo_a` | `dtbo.img` | No matching `msm-id`/`board-id` |
| `Cmdline:` | `abl_a` | `abl.elf` | `androidboot.*` parameters, display name |
| `Exit EBS` | – | – | ABL done, jumps to the kernel |

- Device tree: ABL matches `msm-id`/`board-id` in `dtbo`. The board ID comes from FactoryData; without the Datalogic code, ABL uses the CDT ID (`0x22`, subtype 4) and picks the IDP overlay.
- AVB: hashes of `boot`/`vendor_boot`/`dtbo` must match `vbmeta`.
- Pass: all `Load Image` lines, then `Exit EBS`, then `Linux version`.
- Symptom → suspect:
  - Fastboot → image not loaded/verified (missing partition, empty slot, no matching dtbo), or boot kept failing until retry count ran out.
  - `900E` → crash in UEFI/ABL/kernel (assert, panic, watchdog).
  - Recovery → init asked for it (e.g. vold: no `/metadata` key).
  - Boots but no display → IDP device tree in use (board not identified, or no matching overlay).

### 5. Linux kernel + first-stage init

Log lines in order:

| Log line | Part | Partition | If missing, check |
|---|---|---|---|
| `Linux version 6.6...` | Kernel starts | `boot_a` | `boot.img`, device tree, UART console |
| `Kernel command line` | Parameters from ABL | `abl_a` | `androidboot.*`, `console=` |
| `ufshcd-qcom`, `[sda] Attached SCSI disk` | UFS driver | `vendor_boot_a` | First-stage modules (UFS, clock, pinctrl) |
| `EXT4-fs (dm-N): mounting ...` | Mounts the partitions in `super` | `super` | `fstab`, `super.img`, dm-verity hashes |
| `type=1403 ... lsm=selinux` | SELinux policy loaded, second-stage init is next | `super` | sepolicy |

Count the `EXT4-fs (dm-N): mounting` lines. If there are fewer, a partition in `super` was not mounted:

- LA5 has 7: `system`, `system_ext`, `product`, `vendor`, `odm`, `vendor_dlkm`, `system_dlkm`.
- LA3 has 6: no `system_dlkm`.

- Watch: dm-verity hashtree must match `vbmeta`/`vbmeta_system`; enforced even when unlocked.
- Pass: 7 mounts, then `type=1403`. `/proc/device-tree/model` shows the real device.
- Fails: `verity: metadata block ... corrupted`, `unable to read superblock`, missing block device → reboot to `bootloader`.

### 6. Android userspace (second-stage init)

Log lines in order:

| Log line | Part | Partition | If missing or failed, check |
|---|---|---|---|
| `init: Overriding previous property` | Second-stage init reads `build.prop` | `super` | – |
| `apexd` | APEX packages | `super` | `system` image |
| Driver probe lines (`msm-dwc3`, touch, display) | Second-stage modules | `super` (`vendor_dlkm`) | Module missing, or wrong device tree |
| `F2FS-fs (sda17)` | `userdata` first check | `userdata` | `userdata.img` |
| `F2FS-fs (dm-N)` | `/data` mounted after decryption (vold) | `metadata`, `userdata`, `keymaster_a` | `/metadata` keys, KeyMint |
| `remoteproc ... adsp` (seen only in the LA3 log) | ADSP firmware | `modem_a`, `dsp_a` | Firmware images |
| `init: Could not find 'aidl/<name>'` | A HAL is not registered | `super` (`vendor`) | The HAL in `<name>` is missing or crashed |
| `init: process ... '<service>' exited 4 times` | Service crash loop | `super` | `adb logcat` for that service |
| `avc: denied` | SELinux blocks an access | `super` | sepolicy |

UFS names in the log: `sda2` = `persist`, `sda6` = `super`, `sda9` = `metadata`, `sda12` = `enterprise`, `sda16` = `dlaux`, `sda17` = `userdata`.

- UART hides many `init` lines (`output lines suppressed due to ratelimiting`). Once adb works, use `adb logcat` and `adb shell dmesg`.
- Pass: `adb shell getprop sys.boot_completed` returns `1` (not in the UART log).
- Fails: `No key found in /metadata/...` → reboot to `recovery` (fix: `fastboot erase metadata` + `erase userdata`; this wipes user data).
- HAL/display/USB errors usually do **not** block `boot_completed`.

### AVB verify ↔ partition pairs

| Verify | Hash (checked by ABL) | Hashtree (dm-verity at mount) | Chain |
| --- | --- | --- | --- |
| `vbmeta` | `boot`, `vendor_boot`, `dtbo` | `vendor`, `odm`, `vendor_dlkm`, `system_dlkm` | `recovery`, `vbmeta_system` |
| `vbmeta_system` | – | `system`, `system_ext`, `product` | – |

### LA3 → LA5: what is often missed

Check in boot order:

| Stage | What to port or check | If missed |
|---|---|---|
| XBL | `xbl_config` and `devcfg` for each device (TZ 5.18 → 5.29) | Wrong PMIC settings or I2C/SPI access rights |
| XBL | `download.sh` must not flash the IDP `cdt` and `factory` images | Board is detected as IDP |
| UEFI | Datalogic code: FactoryData, PMIC I2C (`pm_core.c`), charger, battery gauge, power key | `900E` in `PmicDxe`, or `Platform: IDP` |
| ABL | `Board.c`: board ID from FactoryData | IDP overlay is selected |
| ABL | `UpdateCmdLine.c`, `UpdateDeviceTree.c`: `androidboot.*` parameters (`nfc_type`, `product.hardware.sku`, ...) | Android cannot tell the hardware variant |
| ABL | `dtbo`: one overlay for each device and HW revision | No display, no touch |
| Kernel | 5.10 → 6.6: renamed modules (`gcc-ravelin` → `gcc-sm4450`), Datalogic drivers rebuilt for 6.6 | Missing devices, or no storage |
| Kernel | `system_dlkm` in `super`, `fstab` and `vbmeta` | First-stage mount fails |
| Android | `fstab`: `dlaux` and `enterprise` partitions | `/dlaux`, `/enterprise` not mounted |
| Android | `vendor/datalogic`: HALs, kernel modules, sepolicy | Missing features, `avc: denied` |
| AVB | Replace the test keys with the product keys | A locked device should refuse to boot |


# DEBUG

## Detect symptoms

First find where the boot stops, then read the log of that stage. A missing feature (display, touch, USB) is a symptom, not the root cause.

| Symptom | Suspect stage | Note |
| --- | --- | --- |
| USB `05c6:9008` (EDL) | PBL/XBL | XBL missing or signed with the wrong key |
| USB `05c6:900e` (crash dump) | XBL, UEFI, ABL or kernel: panic or watchdog bite | Collect a ramdump right away |
| Goes to **fastboot** | ABL: AVB failed, no matching DTB, retry count is `0`. Or init asked for `reboot,bootloader` | |
| Goes to **recovery** | init (no `/metadata` key) or RescueParty | |
| Loops on the logo, never reaches the launcher | Second-stage init or framework | |
| Android boots but display, touch or USB is missing | Driver, HAL or device tree | Not a boot loop |

```bash
pcat -devices
ID | DEVICE TYPE | DEVICE STATE | SERIAL NUMBER | ADB SERIAL NUMBER | DESCRIPTION
NA | NA          | CRASHED      | 6CFE0B3A      | d68933c6          | Qualcomm USB Composite Device:QUSB_BULK_SN:6CFE0B3A:d68933c6:002/021

# Collect the crash dump (CRASHED state, USB 05c6:900e).
# Dump = raw DDR snapshot (.BIN), not a text log; parse it to strings to get the logs (see 1.2).
pcat -PLUGIN CC -DEVICE <device serial> -DUMPDIR "/opt/Qualcomm/PCAT/AddOns/CrashCollection/MemoryDumps" -RESET TRUE
/opt/Qualcomm/PCAT/AddOns/CrashCollection/MemoryDumps/6CFE0B3A/8K
load.cmm # Maps each .BIN to its physical address (e.g. DDRCS0_0.BIN -> 0x80000000); first line is the boot image Build ID

```


## Find which address range holds the log

The dump is the whole RAM. The log is only a tiny part of it, so you need its start and end address:

```text
 DDRCS0_0.BIN = 2 GB of RAM

 physical address                      offset in file
 0x80000000  +-----------------------+ 0x00000000
             |                       |
             |  other data           |
             |  (code, heap, ...)    |
             |                       |
 0xA7605000  +-----------------------+ 0x27605000  <-- log starts
             |#### Log Buffer #######|                 read only this part (32 KB)
 0xA760D000  +-----------------------+ 0x2760D000  <-- log ends
             |                       |
             |  other data           |
             |                       |
 0xFFFFFFFF  +-----------------------+ 0x7FFFFFFF
```

**Step 1: compare two address tables**

| Table | Tells you | Value |
| --- | --- | --- |
| `load.cmm` (in the dump folder) | Where the `.BIN` file starts in RAM | `DDRCS0_0.BIN` → `0x80000000` |
| `uefiplat.cfg` (in the source) | Where the log starts in RAM, and its size | `"Log Buffer"` → `0xA7605000`, size `0x8000` |

`uefiplat.cfg` path: `chip_code/BOOT.MXF.2.0/boot_images/boot/QcomPkg/SocPkg/Clarence/Common/uefiplat.cfg`

**Step 2: convert the RAM address to a file offset**

```text
start = 0xA7605000
offset = start - file start address = 0xA7605000  - 0x80000000  = 0x27605000
end    = 0x27605000  + 0x8000      = 0x2760D000

=> Log = start (0xA7605000) -> end (0x2760D000)
```

**Step 3: cut out that range and print it as text** (run inside the dump folder)

```bash
# dd reads in blocks of 4096 bytes: skip = offset / 4096, count = size / 4096
dd if=DDRCS0_0.BIN bs=4096 skip=$((0x27605000/4096)) count=$((0x8000/4096)) status=none | strings
```

Log regions on QCM4490:

| Log | RAM address | Offset in `DDRCS0_0.BIN` | Size |
|---|---|---|---|
| `Log Buffer`: XBL + UEFI log, read this one first | `0xA7605000` | `0x27605000` | `0x8000` |
| `XBL boot log`: not named in `uefiplat.cfg`, found by searching for `Format: Log Type` | `0x80600000` | `0x600000` | about `0x2000` |
| `UEFI_LOG`: no readable text in this dump | `0x808E4000` | `0x8E4000` | `0x10000` |

## Extract the XBL Boot Log and UEFI Log Buffer from `DDRCS0_0.BIN`

**Option 1: shell**

```bash
D=/opt/Qualcomm/PCAT/AddOns/CrashCollection/MemoryDumps/6CFE0B3A

# 1. UEFI Log Buffer: offset 0x27605000, size 0x8000
dd if="$D/DDRCS0_0.BIN" bs=4096 skip=$((0x27605000/4096)) count=$((0x8000/4096)) status=none | strings > uefi_log.txt

# 2. XBL Boot Log: find its offset in the first 32 MB (prints 6291464 = 0x600008), then extract it
head -c 32M "$D/DDRCS0_0.BIN" | grep -abo "Format: Log Type"
dd if="$D/DDRCS0_0.BIN" bs=4096 skip=$((0x600000/4096)) count=$((0x2000/4096)) status=none | strings > xbl_log.txt

# 3. Show the crash lines
grep -nE "ERROR|ASSERT" uefi_log.txt
```

**Option 2: Python**

```bash
python3 - << 'EOF'
import re

p = "/opt/Qualcomm/PCAT/AddOns/CrashCollection/MemoryDumps/6CFE0B3A/8K/DDRCS0_0.BIN"
with open(p, "rb") as f:
    # 1. UEFI Log Buffer at 0xA7605000 (offset 0x27605000, size 0x8000)
    f.seek(0x27605000)
    log_buf = f.read(0x8000)
    uefi_txt = re.sub(rb'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\xff]+', b'', log_buf).decode('ascii', errors='ignore')
    print("=== UEFI Log Buffer (0xA7605000) ===")
    print(uefi_txt)

    # 2. XBL Boot Log (search for "Format: Log Type" in the first 32 MB)
    f.seek(0)
    head32 = f.read(32 * 1024 * 1024)
    idx = head32.find(b"Format: Log Type")
    if idx != -1:
        xbl_txt = head32[idx:idx+8192].split(b'\x00\x00')[0].decode('ascii', errors='ignore')
        print(f"\n=== XBL Boot Log (offset 0x{idx:x}) ===")
        print(xbl_txt)
EOF
```
