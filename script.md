# QCM4490

# TOOLS

### Alternatives

```sh
sudo update-alternatives --config java
sudo update-alternatives --config python
```

# BEAGLEBONE BLACK

### Build module
```sh
BR=/media/truongnguyen/1tb/learn/buildroot
KDIR=$BR/output/build/linux-6.18.1
export PATH=$BR/output/host/bin:$PATH
make -C "$KDIR" ARCH=arm CROSS_COMPILE=arm-linux- M=${PWD} modules -j$(nproc)

```

# RASPBERRY
### AAOS
```sh
adb shell ip link add dev vcan0 type vcan
adb shell ip link set vcan0 up
adb shell cansend vcan0 3A0#53181D1382000000
adb shell candump vcan0
adb logcat -c ; adb logcat -v color | grep -iE "VendorVehicleHardware|TxRxHandler"
```
