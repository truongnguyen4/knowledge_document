# QCM4490 – Debug

# DUMP INFORMATION

### Device tree

```sh
adb shell cat /proc/device-tree/model
```

```sh
adb shell cat /proc/device-tree/compatible | tr '\0' '\n'
adb pull /sys/firmware/fdt device_tree_blob.dtb
dtc -I dtb -O dts device_tree_blob.dtb -o device_tree_source.dts
cat device_tree_source.dts
```

### Kernel config

```sh
adb shell zcat /proc/config.gz > .config
adb pull /proc/config.gz && gunzip config.gz
gunzip config.gz
cat config
```

# DEBUG

### Kernel
```sh
# mount debugfs to access kernel debug nodes
mount -t debugfs none /sys/kernel/debug

# set kernel log level to minimum to reduce console output
su 0 dmesg -n 1           
 
# read slot information 
fastboot getvar all 

# reset bootable retry-count 
fastboot set_active <slot> 
```

Log level kernel
```sh
# 1. boot cmdline (memor15-*.dts -> montague.dtsi -> ravelin.dtsi)
luca_qcm4490/kernel/kernel_platform/qcom/proprietary/devicetree/qcom/ravelin.dtsi#26
loglevel=6 => loglevel=8

# 2. init overrides /proc/sys/kernel/printk after boot, must change too
luca_qcm4490/vendor/vendor/qcom/proprietary/kernel-scripts/init.qti.kernel.rc#81   (on boot)
"4 6 1 7" => "8 8 1 8"
luca_qcm4490/vendor/device/qcom/common/rootdir/etc/init.qcom.sh#469               (late_start, user build branch)
"4 4 1 4" => "8 8 1 8"

# verify
adb shell cat /proc/cmdline | tr ' ' '\n' | grep loglevel   # loglevel=8
adb shell cat /proc/sys/kernel/printk                       # 8 8 1 8
```

### RTC time
```sh
adb shell cat /sys/class/rtc/rtc0/since_epoch
adb shell 'echo "$(od -An -tu8 /mnt/vendor/persist/time/ats_1 | tr -d " ")"'

# reset time offset
adb shell 'for f in /mnt/vendor/persist/time/ats_* /data/vendor/time/ats_*; do dd if=/dev/zero of=$f bs=8 count=1; done'
adb shell sync
adb reboot

# test: wrong date + wifi
adb shell svc wifi disable
adb shell settings put global auto_time 0
adb shell date 010112002020
adb shell svc wifi enable
adb logcat -d | grep -aE "CTRL-EVENT-EAP|Certificate verification|not yet valid|SSL3 alert|SSID-TEMP-DISABLED"
```

### Wifi

```sh
adb pull /data/misc/keystore/persistent.sqlite
adb pull /data/misc/apexdata/com.android.wifi/WifiConfigStore.xml
```

### Doze mode

```sh
adb shell dumpsys deviceidle force-idle
adb shell dumpsys deviceidle unforce
adb shell dumpsys deviceidle disable
adb shell dumpsys battery reset
adb shell dumpsys deviceidle | grep -iE "state|enable"      # mState=ACTIVE | IDLE
adb shell dumpsys deviceidle whitelist +/-/=<package>
adb shell dumpsys deviceidle whitelist =net.soti.mobicontrol.androidwork
```

### xPCAT / QFIL

```sh
sudo apt install ./QualcommPackageManager3.3.0.131.7.Linux-x86.deb
mono --version
qpm-cli --product-list
qpm-cli --uninstall pcat
qpm-cli --license-activate qud
qpm-cli --license-activate quts
qpm-cli --license-activate pcat
qpm-cli --install qud
qpm-cli --install quts
qpm-cli --install pcat
```

- QPM3: https://qpm.qualcomm.com/#/main/tools/details/QPM3
- PCAT: https://docs.qualcomm.com/doc/80-88500-5/topic/install_product_configuration_assistant_tool_pcat.html

### Brightness (symbols)

```
mPersistBrightnessNitsForDefaultDisplay
mBrightnessLevelsLuxMap
mBrightnessLevelsNits
mNitsToBrightnessSpline
ConvertLinearToGammaFloat()
UpdateSlider() -> animateSliderTo()
```

### SOTI

```
URL:          https://s006167.mobicontrolcloud.com/MobiControl/oauth/logon
Enrollment:   NGKFUZ56
Account:      afw#mobicontrol
Web login:    huynh_khoa / huynh_khoa
Wifi:         Datalogic-RD-001 / Mc2Sol25!!
```

### input (keypad)

```
input_report_key
input_report_rel
input_report_abs
input_report_switch
input_sync
```

```
adb shell insmod /vendor_dlkm/lib/modules/dl_keypad.ko
adb shell insmod /vendor_dlkm/lib/modules/tca8418_keypad.ko
```

```
adb shell 'echo 1 > /sys/class/misc/dl_virtual_keys/refresh_keyboard_from_factory'
```

```
cd /aosp/kernel/kernel_platform/msm-kernel
make O=/aosp/kernel/kernel_platform/out/msm-waipio-parrot-gki/msm-kernel \
     ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu- \
     M=/aosp/vendor/vendor/datalogic/kernel-modules/dl_keypad/drivers \
     KBUILD_EXTRA_SYMBOLS=/aosp/vendor/out/target/product/parrot/obj/DLKM_OBJ/vendor/datalogic/kernel-modules/device-config/drivers/Module.symvers \
     modules
```
