# Tomcat HW ↔ SW map

Board: Memor 17 (`tomcat_pda`, M17 WWAN), SoC QCM4490.
Companion to two diagrams:
- `tomcat_block_diagram.drawio` (+ `.pdf`): who talks to the SoC, over which bus
- `tomcat_power_tree.drawio`: who powers what

Sources (2026-12-31):
- Live DT: `/sys/firmware/fdt` on the Android 15 build `3.30.001.20261120s`
- sysfs: `/sys/bus/{i2c,spi,spmi}/devices`
- Schematics: M17 DVT mainboard `ST7250B_SCH_MB_V3`, UB board, backup battery board

How to use: device does not come up → find it in the block diagram (which bus) → find its row here (address, pins, driver, supply) → check each item on the device.

## 1. Reading the block diagram

| Shape | Meaning |
| --- | --- |
| White box | Control / power chip: SoC, PMIC, driver, switch, codec, RF |
| Yellow note | End device: sensor, camera, LED, memory, connector, antenna |
| Dashed arrow (yellow) | Reference to the block with the same name (same device, no long wire) |
| Dashed box | Reserved, not populated / not enabled |
| Grey italic | Board variant only (WWAN, WLAN+RFID) |
| One trunk + drops | Several chips on the same bus |

Power is not drawn in the block diagram. See the power tree.

## 2. I2C buses

`addr` = 7-bit address. `drv` = bound driver (`-` = none bound). GPIO names: `tlmm N` = SoC GPIO, `pm6450 gpio N` = PMIC GPIO over SPMI (DT number = schematic GPIO_0N), `ioexp N` = TCA6416 pin.

### NFC_I2C: SoC GPIO4/5 = `i2c@980000` = `i2c-0`
| Chip (U) | addr | DT node / drv | Pins | Note |
| --- | --- | --- | --- | --- |
| NFC PN7161A1 (U602, UB board) | 0x28 | `nxpnfc@28` / `nxp,nxpnfc` | IRQ tlmm 9, VEN tlmm 6, FW_DWNLD tlmm 8 | |
| Backup-battery charger AW32001A (U8606, backup battery board) | 0x49 | `aw32001a@49` / - | | not in HW block diagram |
| Battery-swap DC-DC SGM62110 | 0x75 | `sgm62110_battswap@75` / - | | not in HW block diagram |

### TP_I2C: SoC GPIO10/11 = `i2c@984000` = `i2c-1`
| Chip | addr | DT node / drv | Pins | Supply |
| --- | --- | --- | --- | --- |
| Touch IC (CHSC) | 0x2e | `smtouch@2e` / `semi_touch` | reset tlmm 12, IRQ tlmm 13 | `touch_panel_vcc` (enable ioexp 13) |

### BAT_I2C: SoC GPIO18/19 = `i2c@98c000` = `i2c-2`
| Chip (U) | addr | DT node / drv | Pins | Note |
| --- | --- | --- | --- | --- |
| Battery EEPROM AT24C01C | 0x50 | `at24c01c@50` / `at24_eeprom` | | in the battery pack |
| Fuel gauge bq27750 | 0x55 | `ti,bq27750@55` / `bq27xxx-battery` | | in the battery pack |
| Wireless RX NU1619 | 0x61, 0x62 | `wlc_nu1619_fw@61`, `wlc_nu1619@62` / `nu1619-fw`, `nu1619` | VBUS-in tlmm 100 | |
| 3P3 DC-DC SGM62110 (U4204) | 0x75 | `sgm6211x_gpio@75` / `sgm6211x-boost` | | |

### APPS_I2C: SoC GPIO24/25 = `i2c@a8c000` = `i2c-3`
| Chip (U) | addr | DT node / drv | Pins | Note |
| --- | --- | --- | --- | --- |
| Camera PMIC PM8010 (U3201) | 0x08, 0x09 | `pm8010m@8`, `pm8010m@9` / `i2c_pmic` | | 6 LDOs for the cameras |
| IO expander TCA6416 (U1701) | 0x20 | `gpio@20` / `pca953x` | IRQ tlmm 28 | drives keys, scanner reset, scanner/touch rail enables |
| BL LED driver AW99703 (U2901) | 0x36 | `aw99703-bl@36` / `aw99703-bl` | HWEN = pm6450 gpio 6 (panel `qcom,platform-bklight-en-gpio`) | |
| USB-C audio switch FSA4480 | 0x42 | `fsa4480@42` / `fsa4480-driver` | | in DT, not found on the MB schematic |
| RGB LED driver AW2015A | 0x64 | `awinic@64` / `aw2015_led` | | charging LED |
| LCM bias AW37501 (U2902) | - | no Linux node | EN tlmm 127, ENN pm6450 gpio 1 | enabled as `display_panel_avdd` / `avee` regulators |

### SNSR_I2C (GPIO128/129), SNS1_I2C (GPIO130/131)
Sensors BMI320 (U4402), QMC6308, SX9375 ×2 (U6300/U6301), STK33562 (U4409), BMP580 (U4403).
Not in the Linux DT: owned by the sensor DSP (ADSP), reached from Android through the sensors HAL, not `/sys/bus/i2c`.

### DC_I2C (GPIO50/51)
`i2c@a84000`, `status = "disabled"`. Reserved.

## 3. Camera CCI (camera-only I2C)
Controller `qcom,cci0@ac15000`. Master 0 = GPIO44/45 (CCI_I2C0), master 1 = GPIO46/47 (CCI_I2C1). Image data goes over CSI, not CCI.

| Device | CCI master | Pins | Supplies |
| --- | --- | --- | --- |
| Rear cam 13M (`cam-sensor0`) + actuator, EEPROM | 0 | MCLK0 tlmm 36, reset tlmm 40 | PM8010 L1 vdig, L3 vana, L5 vio, L7 vaf |
| Front cam 8M (`cam-sensor1`) + EEPROM | 1 | MCLK2 tlmm 38, reset tlmm 41 | PM8010 L2 vdig, L6 vana, L5 vio |
| 2D scanner camera (`cam-sensor2`) | not set in DT (driver default 0); HW diagram shows only CSI1 + SPI | reset ioexp 0 | `scanner_3p3_vnan`, `scanner_gpio_vdig`, `scanner_gpio_vio` |
| Flash (`camera-flash@0`, AW36423) | 0 | pm7250b gpio 2 | PM8010 L5 vio |

## 4. SPI, UART, PCIe

| Function | SoC pins | DT node | Linux | Device |
| --- | --- | --- | --- | --- |
| Scanner SPI | CS 43, CLK 48, MOSI 90, MISO 91 | `spi@a90000` | `spi0.0` (`spidev`) | 2D scanner control |
| BT UART (HS) | GPIO14-17 | `qcom,qup_uart@988000` | | WCN6856 BT |
| Debug console | GPIO22/23 | `qcom,qup_uart@a88000` | console | debug board (WLAN+RFID: via UART switch DIO3212) |
| WL_UART | GPIO34/35 | `qcom,qup_uart@980000` | disabled | |
| Wi-Fi | PCIE0 | `qcom,pcie@1c00000` | | WCN6856 WLAN |

## 5. SPMI (PMICs)
Controller `qcom,spmi@c42d000` = `spmi-0`. Node `X-YY` in `/sys/bus/spmi/devices` = bus X, SID YY.

| SID | DT name | Chip (U) | Role |
| --- | --- | --- | --- |
| 0 | pmk8350 | PMK4450 (U1801) | PON (PWR / VOL- keys), RTC, clocks (XO, BB/RF clocks, sleep clock) |
| 1 | pm6450 | PM4450 (U1901) | main PMIC: SoC rails, PHY rails, GPIOs |
| 4 | pm8010 | PM4450C (U2501) | extra LDOs (`VREG_xxE`) |
| 8, 9 | pm7250b | PM7250B (U2601) | charger: makes VPH_PWR, CC detection, coin motor, scan LED |

## 6. GPIO-only devices

| Device | Pins |
| --- | --- |
| Keys | VOL+ tlmm 53 (`gpio_keys`); SCAN_L ioexp 10, SCAN_R ioexp 8, PTT ioexp 2, scan handle ioexp 14; PWR, VOL- on PMK4450 |
| Display panel (default `xm91080_v4_boe`) | reset tlmm 92, BL enable pm6450 gpio 6 |
| Panel rails | `display_panel_avdd` tlmm 127, `display_panel_avee` pm6450 gpio 1, `display_panel_vddio` pm7250b gpio 11 |

Bring-up note: the panel nodes `xm91080_v4_boe` and `casil_xm91080` set the BL enable GPIO; `xm91080g_liansi` and `ili7807d_huashi` do not.

## 7. DT vs HW block diagram

| HW diagram says | DT / schematic says |
| --- | --- |
| SCAN_KEY_L/R, PTT on SoC GPIOs | On the IO expander TCA6416 |
| PWR_KEY on SoC | On PMK4450 (PON) |
| SAR sensors SX9372 | SX9375 on the M17 MB |
| Sensors on SoC I2C | Not in the Linux DT (sensor DSP) |
| APPS_I2C: no FSA4480 | FSA4480 @0x42 in DT |
| NFC_I2C: NFC only | Also backup-battery chips (no driver bound) |
| BAT_I2C: battery | Battery = gauge bq27750 + EEPROM |
| LCM bias on APPS_I2C | No Linux node; only its enable pins are used |
| 2D scanner: CSI1 + SPI | DT also has a scanner camera node under CCI0 (master not set) |

## 8. Rebuild the data
```bash
adb exec-out cat /sys/firmware/fdt > fdt.dtb && dtc -I dtb -O dts -s fdt.dtb -o fdt.dts
adb shell 'for d in /sys/bus/i2c/devices/*-*; do echo "$(basename $d) $(cat $d/name) drv=$(basename $(readlink $d/driver))"; done'
adb shell 'for d in /sys/bus/i2c/devices/i2c-*; do echo "$(basename $d) $(readlink -f $d/of_node)"; done'
adb shell 'for d in /sys/bus/spmi/devices/*-*; do echo "$(basename $d) $(basename $(readlink -f $d/of_node))"; done'
```
