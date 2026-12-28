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

Paths in the "LA3 reference source" column are abbreviated as follows; numbers after `:` are line numbers:

- `BOOT/` = `/home/truongnguyen/srcs_2/4490_LA3_user/chip_code/BOOT.MXF.2.0/boot_images/boot/`
- `TZ/` = `/home/truongnguyen/srcs_2/4490_LA3_user/chip_code/TZ.XF.5.18/trustzone_images/`
- `DT/` = `/home/truongnguyen/srcs_2/4490_LA3_user/kernel/kernel_platform/qcom/proprietary/devicetree/qcom/`
- `PROP/` = `/home/truongnguyen/srcs_2/4490_LA3_user/vendor/vendor/qcom/proprietary/`
- `ABL/` = `/home/truongnguyen/srcs_2/4490_LA3_user/vendor/bootable/bootloader/edk2/QcomModulePkg/`
- `KER/` = `/home/truongnguyen/srcs_2/4490_LA3_user/kernel/kernel_platform/msm-kernel/`
- `DLKM/` = `/home/truongnguyen/srcs_2/4490_LA3_user/vendor/vendor/datalogic/kernel-modules/`
- `DEV/` = `/home/truongnguyen/srcs_2/4490_LA3_user/vendor/device/qcom/parrot/`

Paths in the "LA5 output" column are relative to `/home/truongnguyen/srcs_1/4490_LA5_userdebug/`, with these abbreviations. "prebuilt" = the binary is already committed in `chip_code`, no build needed to get it:

- `BOOT_OUT/` = `chip_code/BOOT.MXF.2.0/boot_images/boot/QcomPkg/SocPkg/Clarence/Bin/LAA/RELEASE/`, built by `localbuild.sh --proprietary boot`
- `TZ_OUT/` = `chip_code/TZ.XF.5.29/trustzone_images/build/ms/bin/BADAANAA/`, built by `localbuild.sh --proprietary tz`
- `TA_OUT/` = `chip_code/TZ.APPS.1.29/qtee_tas/build/ms/bin/BADAANAA/`
- `AOP_OUT/` = `chip_code/AOP.HO.4.0/aop_proc/build/ms/bin/AAAAANAZO/clarence/`
- `META_OUT/` = `chip_code/QCM4490.LA.5.0/common/build/bin/`, built by `localbuild.sh --proprietary meta`
- `VENDOR_OUT/` = `vendor/out/target/product/parrot66/`, built by `localbuild.sh --vendor`

### 2.1. XBL Loader (13 files)

| # | File | Partition | LUN | Name in log | Purpose | If missing | LA5 output | LA3 reference source |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `xbl_s.melf` | `xbl_a` | 1 | (loaded by PBL) | First bootloader: initializes clocks, PMIC, DDR, loads the next images | - | `BOOT_OUT/xbl_s.melf` | - |
| 2 | `multi_image.mbn` | `multiimgoem_a` | 1 | OEM_MISC | Hashes/signature to authenticate several images at once | - | `META_OUT/multi_image.mbn` | - |
| 3 | `xbl_config_nebula_pda.elf` | `xbl_config_a` | 1 | XBL Config | Per-board hardware configuration for XBL | **Missing device tree to initialize HW** | `BOOT_OUT/xbl_config_nebula_pda.elf` | `BOOT/Settings/M15/`<br>`BOOT/Settings/SW/Core/Boot/boot-m15.dtsi`<br>`BOOT/QcomPkg/SocPkg/Clarence/LAA/create_xbl_config_m15.json`<br>`BOOT/QcomPkg/SocPkg/Clarence/buildconfig.json:88-97,296-310` |
| 4 | `shrm.elf` | `shrm_a` | 4 | SHRM | Firmware managing DDR at runtime | - | `BOOT_OUT/shrm.elf` | - |
| 5 | `m15_cdt.bin` | `cdt` | 3 | CDT | Board ID (platform, major, subtype) | **Incorrect or missing device tree** | `chip_code/BOOT.MXF.2.0/boot_images/boot/QcomPkg/Tools/m15_cdt.bin` | `BOOT/QcomPkg/Tools/m15_cdt.bin`<br>`BOOT/QcomPkg/Tools/m15_cdt.xml` |
| 6 | `XblRamdump.elf` | `xbl_ramdump_a` | 4 | RamDump (0 bytes on normal boot) | Dumps RAM over USB on crash | - | `BOOT_OUT/XblRamdump.elf` | `BOOT/QcomPkg/SocPkg/Clarence/Library/MDPPlatformLibBoot/MDPPlatformLib.c`<br>`BOOT/QcomPkg/XBLLoader/FlashlessSahara/boot_sahara.c`<br>`BOOT/QcomPkg/XBLLoader/FlashlessSahara/boot_sahara_internal.h` |
| 7 | `aop_devcfg.mbn` | `aop_config_a` | 4 | AOP Config | Configuration for AOP | - | `AOP_OUT/aop_devcfg.mbn` (prebuilt) | - |
| 8 | `aop.mbn` | `aop_a` | 4 | AOP | Power and sleep management firmware | - | `AOP_OUT/aop.mbn` (prebuilt) | - |
| 9 | `cpucp.elf` | `cpucp_a` | 4 | CPUCPFW | CPU frequency/voltage management firmware | - | `chip_code/CPUCP.FW.1.0/cpucp_proc/clarence/cpucp/cpucp.elf` (prebuilt) | - |
| 10 | `devcfg_m15.mbn` | `devcfg_a` | 4 | QSEE Dev Config | TZ configuration: I2C/SPI/UART access permissions | **HW not working** | `TZ_OUT/devcfg_m15.mbn` | `TZ/core/settings/buses/qup_accesscontrol/qupv3/config/clarence/QUPAC_Access_M15.c`<br>`TZ/core/settings/buses/qup_accesscontrol/qupv3/config/clarence/QUPAC_Access_M15.xml`<br>`TZ/core/settings/buses/qup_accesscontrol/qupv3/build/qupac_hoya_settings.scons:103-104,131-132,146-152`<br>`TZ/ssg/bsp/devcfg/build/SConscript:636-644`<br>`TZ/build/ms/build_config_deploy_clarence.xml:59-60`<br>`TZ/core/settings/buses/i2c/qupv3/config/clarence/tz/i2c_devcfg.c:13-16`<br>`TZ/ssg/securemsm/trustzone/qsee/mink/oem/config/common/keymaster_oem_config.xml` |
| 11 | `tz.mbn` | `tz_a` | 4 | QSEE | TrustZone OS (QSEE) | - | `TZ_OUT/tz.mbn` (prebuilt) | - |
| 12 | `hypvm.mbn` | `hyp_a` | 4 | QHEE | Hypervisor | - | `TZ_OUT/hypvm.mbn` (prebuilt) | - |
| 13 | `uefi.elf` | `uefi_a` | 4 | APPSBL | UEFI: display, USB, UFS, charger drivers; loads ABL | **Blocks boot** | `BOOT_OUT/uefi.elf` | `BOOT/QcomPkg/Library/DLHwVersionLib/`<br>`BOOT/QcomPkg/Library/DLPartitionsLib/`<br>`BOOT/QcomPkg/Include/Library/DLHwGpioType.h`<br>`BOOT/QcomPkg/Include/Library/DLHwVersionLib.h`<br>`BOOT/QcomPkg/Include/Library/DLPartitionsLib.h`<br>`BOOT/QcomPkg/QcomPkg.dec:313-315`<br>`BOOT/QcomPkg/SocPkg/Clarence/Common/Core.dsc.inc:253-254`<br>`BOOT/QcomPkg/SocPkg/Clarence/Library/PmicLib/core/la/pm_core.c:184-185,226-278`<br>`BOOT/QcomPkg/SocPkg/Clarence/Library/MDPPlatformLib/`<br>`BOOT/QcomPkg/SocPkg/Clarence/Common/Core.fdf`<br>`BOOT/QcomPkg/Settings/Panel/`<br>`BOOT/QcomPkg/Library/ChargerLib/target/wapio/ChargerLibTarget.c`<br>`BOOT/QcomPkg/Library/BatteryGaugeLib/`<br>`BOOT/QcomPkg/Drivers/QcomChargerDxe/QcomChargerPlatform.c`<br>`BOOT/QcomPkg/Drivers/ChargerExDxe/ChargerExProtocol.c` |

### 2.2. XBL Core / UEFI (7 files)

| # | File | Partition | LUN | Purpose | If missing | LA5 output | LA3 reference source |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 14 | `imagefv.elf` | `imagefv_a` | 4 | Boot logo and battery/charging images | -| `BOOT_OUT/imagefv.elf` | `BOOT/QcomPkg/SocPkg/Clarence/LAA/ImageFv.fdf.inc:82-110`<br>`BOOT/QcomPkg/Logo/Common/logo_*.bmp`<br>`BOOT/QcomPkg/Application/QcomChargerApp/battery_symbol_NotAuthentic.bmp` |
| 15 | `uefi_sec.mbn` | `uefisecapp_a` | 4 | TA for secure UEFI variable storage | - | `TA_OUT/uefi_sec.mbn` (prebuilt) | - |
| 16 | `featenabler.mbn` | `featenabler_a` | 4 | TA enabling chip features by license | - | `TA_OUT/featenabler.mbn` (prebuilt) | - |
| 17 | `storsec.mbn` | `storsec` | 4 | Storage security TA | - | `TA_OUT/storsec.mbn` (prebuilt) | - |
| 18 | `keymint.mbn` | `keymaster_a` | 4 | TA managing Android crypto keys (KeyMint) | - | `TA_OUT/keymint.mbn` (prebuilt) | - |
| 19 | `qupv3fw.elf` | `qupfw_a` | 4 | Firmware for the I2C/SPI/UART engines (QUP) | - | `chip_code/QCM4490.LA.5.0/common/core_qupv3fw/Clarence/qupv3fw.elf` (prebuilt) | - |
| 20 | `abl.elf` | `abl_a` | 4 | Fastboot, verified boot, DT selection, kernel loading | **Block boot** | `VENDOR_OUT/abl.elf` | `ABL/Library/DLHwVersionLib/`<br>`ABL/Library/DLPartitionsLib/`<br>`ABL/Include/Library/DLHwVersionLib.h`<br>`ABL/Include/Library/DLPartitionsLib.h`<br>`ABL/QcomModulePkg.dsc:204-205`<br>`ABL/Library/BootLib/BootLib.inf:102`<br>`ABL/Library/BootLib/Board.c`<br>`ABL/Library/BootLib/UpdateCmdLine.c`<br>`ABL/Library/BootLib/UpdateDeviceTree.c`<br>`ABL/Library/BootLib/LocateDeviceTree.c`<br>`ABL/Library/BootLib/DLChargingProfile.c`<br>`ABL/Library/FastbootLib/FastbootCmds.c`<br>`ABL/Library/avb/OEMPublicKey.h`<br>`ABL/Application/LinuxLoader/LinuxLoader.c` |

### 2.3. ABL (4 files)

ABL (`abl.elf`) loads and verifies these files before starting the kernel (`VerifiedBoot.c`).

| # | File | Partition | LUN | Purpose | If missing | LA5 output | LA3 reference source |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 21 | `boot.img` | `boot_a` | 4 | Kernel (GKI) | - | `VENDOR_OUT/boot.img` | - |
| 22 | `vendor_boot.img` | `vendor_boot_a` | 4 | Early-stage vendor drivers (.ko), DTB, cmdline | **Kernel panic** | `VENDOR_OUT/vendor_boot.img` | `DLKM/`<br>`KER/arch/arm64/configs/vendor/parrot_GKI.config:390-432`<br>`KER/drivers/hwmon/`<br>`KER/drivers/input/dl_dual_trigger/`<br>`KER/drivers/input/keyboard/`<br>`KER/drivers/input/touchscreen/`<br>`KER/drivers/leds/`<br>`KER/drivers/misc/`<br>`DT/ravelin.dtsi`<br>`DT/ravelin-pinctrl.dtsi` |
| 23 | `dtbo.img` | `dtbo_a` | 4 | Per-board device tree overlays | **Incorrect or missing DTBO** | `VENDOR_OUT/dtbo.img` | `DT/Makefile:623-638,683-698`<br>`DT/memor15-*`<br>`DT/tomcat-*`<br>`PROP/display-devicetree/Kbuild:85-88`<br>`PROP/display-devicetree/display/memor15-*`<br>`PROP/display-devicetree/display/tomcat-*`<br>`PROP/audio-devicetree/Kbuild:41-43`<br>`PROP/audio-devicetree/memor15-*`<br>`PROP/audio-devicetree/tomcat-*`<br>`PROP/camera-devicetree/memor15-*`<br>`PROP/camera-devicetree/tomcat-*` |
| 24 | `vbmeta.img` | `vbmeta_a` | 4 | AVB hashes/signature to authenticate the Android images | **AVB verification failure (Block boot)** | `VENDOR_OUT/vbmeta.img` | `DEV/parrot.mk:206-215`<br>`DEV/BoardConfig.mk:143-153` |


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
