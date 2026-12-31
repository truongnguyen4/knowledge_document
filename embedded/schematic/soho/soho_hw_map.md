# Soho HW ↔ SW map

Board: Datalogic SOHO (Joya Smart), **WLAN SKU, DVT**. SoC QCS4490 (DT `qcom,montague-idp`, parrot), kernel 5.10, Android 15.

Companion diagrams (same folder):
- `soho_block_diagram.drawio`: who talks to whom (buses, pins).
- `soho_power_tree.drawio`: who powers what. Per-rail table: `soho_power_rails.md`.

Sources:
- MB DVT schematic `ST7768A_SCH_MB_V3_20250708_FINAL_Update.pdf` (sheet numbers below, e.g. "sheet 17").
- SUB board `SOHO_SCH_SUB_V2_20250508.pdf` (Type-C J106, battery connector).
- Flex FPCs: TOF_FLASH (TOF, barometer, flash LED), WLC (IrDA, hall sensors), LED.
- Live DT and sysfs from a soho unit (adb root).
- `SOHO_GPIO_Configuration_V1_250224.xlsx` is older than the DVT schematic. Where they differ, the schematic wins.

No official block diagram or power tree PDF exists for the soho device (only for the cradle). The diagrams here are built from the schematic + DT.

SOHO WLAN has **no** modem, SDR, SIM, SD card, front camera. USB is 2.0 only.

## 1. Reading the block diagram

| Shape | Meaning |
| --- | --- |
| Grey box | SoC |
| Light grey box | PMIC |
| White box | control / power chip (driver, switch, regulator) |
| Yellow note | end device (sensor, camera, LED, memory, connector, antenna) |
| Dashed step arrow | reference to a block with the same name, drawn again to avoid a long wire |
| Dashed box | reserved / alternate BOM part |
| Red line | power flow, simplified |

Wire label = SoC GPIO numbers + Linux bus. `(ADSP)` = bus owned by the sensor DSP, not visible in `/sys/bus/i2c`.

## 2. I2C buses

`i2c-N` = Linux bus number. `tlmm N` = SoC GPIO N. `ioexp N` = TCA6416 pin N.

### i2c-0: NFC_I2C (GPIO4/5), `i2c@980000`
| Chip (U) | Addr | DT node / driver | Pins | Note |
| --- | --- | --- | --- | --- |
| NFC PN7221 (U4601) | 0x28 | `nxpnfc@28` / `nxp,nxpnfc_pn72xx` | INT tlmm 9, EN tlmm 6, mode ioexp 12 | Boost TPS61178 (U4600), EN tlmm 106. Clock LN_BB_CLK2 |

### i2c-1: TS_I2C (GPIO10/11), `i2c@984000`
| Chip (U) | Addr | DT node / driver | Pins | Note |
| --- | --- | --- | --- | --- |
| Touch IC (on LCM FPC) | 0x2e | `smtouch@2e` / `semi_touch` | RST tlmm 12, INT tlmm 13 | Supply `touch_panel_vcc` (EN ioexp 13) |

### i2c-2: BAT_I2C (GPIO18/19), `i2c@98c000`
| Chip (U) | Addr | DT node / driver | Pins | Note |
| --- | --- | --- | --- | --- |
| Fuel gauge bq27750 (in pack) | 0x55 | `ti,bq27750@55` / `bq27xxx-battery` | | `/sys/class/power_supply/bq27750-0` |
| EEPROM (in pack) | 0x50 | `at24c01c@50` / `at24_eeprom` | | Pack info |
| Wireless RX NU1619 (U2702) | 0x61, 0x62 | `wlc_nu1619_fw@61` / `nu1619-fw`, `wlc_nu1619@62` / `nu1619` | INT tlmm 102, PG tlmm 42, EN ioexp 15 | 5 V supply switch U2703 (EN tlmm 100) |
| 3.3 V buck-boost SGM62110 (U4204) | 0x75 | `sgm6211x_gpio@75` / `sgm6211x-boost` | EN PM7250B gpio 5 | Makes DC_3P3V_SYS |

### i2c-3: APPS_I2C (GPIO24/25), `i2c@a8c000`
| Chip (U) | Addr | DT node / driver | Pins | Note |
| --- | --- | --- | --- | --- |
| Camera LDO PM8010 (U3201) | 0x08, 0x09 | `pm8010m@8/@9` / `i2c_pmic` | INT tlmm 52, RST tlmm 29 | Rear camera rails |
| IO expander TCA6416 (U1701) | 0x20 | `gpio@20` / `pca953x` | INT tlmm 28, RST tlmm 97 | Pin map in §6 |
| Backlight AW99703 (U2901) | 0x36 | `aw99703-bl@36` / `aw99703-bl` | EN pm6450 gpio 6, PWM pm6450 gpio 7 | LCD_LED_A |
| RGB LED AW2015A (U3307) | 0x64 | `awinic@64` / `aw2015_led` | | Charging LED |
| AW21012 (U3302) | 0x21 | `aw210xx_led@21` / **no driver bound** | | MVT BOM part, not fitted on DVT |
| LCM bias AW37501 (U2902) | 0x3E | **no Linux node** | EN tlmm 127, ENN pm6450 gpio 1 | Used as regulators `display_panel_avdd` / `avee` |
| FSA4480 | 0x42 | `fsa4480@42` / `fsa4480-driver` | | **Not on the soho schematic** (tomcat DT leftover) |

### SNSR_I2C (GPIO128/129), SNS1_I2C (GPIO130/131): sensor DSP
Not in the Linux DT. Owned by ADSP, reached through the sensors HAL.

| Bus | Chip (U) | Pins |
| --- | --- | --- |
| SNSR_I2C | IMU BMI320 (U4402) | INT tlmm 61 |
| SNSR_I2C | Compass MMC5603 (U4401) | |
| SNS1_I2C | SAR SX9378 (U6300) | INT tlmm 121 |
| SNS1_I2C | TOF VI5301 (TOF FPC) | XSHUT tlmm 117, GPIO tlmm 58, power EN tlmm 7 |
| SNS1_I2C | Barometer BMP580 (TOF FPC) | INT tlmm 62 |

## 3. Camera CCI
Controller `cci0`. Master 0 = GPIO44/45. Master 1 (GPIO46/47) is enabled in DT but **nothing is connected** (no front camera).

| Device | CCI master | Pins | Supplies |
| --- | --- | --- | --- |
| Rear cam 13M J3001 (`cam-sensor0`) + EEPROM + actuator | 0 | MCLK0 tlmm 36, RST tlmm 40, data CSI0 | PM8010 L1 vdig, L3 vana, L5 vio, L7 vaf |
| Flash AW36515 U3701 (`camera-flash@0`) | 0 | strobe / TX on PM7250B gpio 2 / 3 | VPH_PWR |
| Scanner camera (`cam-sensor2`, cell-index 6) | DT: 0 | | scanner regulators. Schematic draws the scanner on SPI + CSI1 only |

## 4. SPI, UART, PCIe, audio

| Function | SoC pins | DT node | Linux | Device |
| --- | --- | --- | --- | --- |
| Scanner SPI | 43, 48, 90, 91 | `spi@a90000` | `spi0.0` (`spidev`) | Scanner engine J3501 (driver `datalogic,xenon`) |
| eSE SPI | 26, 27, 50, 51 | none claimed by Linux | | STSAFS320 (U4604), reset tlmm 41. Likely secure world (not verified) |
| BT UART | 14-17 | `qup_uart@988000` | | WCN6856 BT |
| Debug console | 22/23 | `qup_uart@a88000` | console | UART switch DIO3212 U4501 (sel tlmm 126) → debug FPC or IrDA MCU |
| Wi-Fi | PCIe0 (WAKE 31, RST 32, CLKREQ 107) | `pcie@1c00000` | | WCN6856 WLAN (EN tlmm 95; BT EN tlmm 39) |
| Codec | SWR 109-114, RST 96 | | | WCD9370 (U2801) |
| Smart PA | SWR 119/120, EN 99 | | | WSA8830 (U3402) → speaker |
| Mic | DMIC1 115/116 | | | MIC4801, LDO EN tlmm 59 |

## 5. SPMI (PMICs)
Controller `qcom,spmi@c42d000` = `spmi-0`. `spmi-1` / `spmi-2` are debug views of the same chips.

| SID | DT name | Chip (U) | Role |
| --- | --- | --- | --- |
| 0 | pmk8350 | PMK4450 (U1801) | PON (PWR key, RESIN), RTC, clocks: CLK1 SoC, CLK2 NFC, CLK3 WCN, sleep clock |
| 1 | pm6450 | PM4450 (U1901) | Main PMIC. GPIO1 BIAS_ENN, 6/7 backlight EN/PWM |
| 4 | pm8010 | PM4450C (U2501) | Extra LDOs `VREG_xxE` |
| 8, 9 | pm7250b | PM7250B (U2601) | Charger, VPH_PWR, Type-C CC, ERM vibrator. GPIO2/3 flash, 5 DC_3V3_EN, 11 LCD IOVDD EN |

## 6. GPIO-only devices

| Device | Pins |
| --- | --- |
| Keys | SCAN tlmm 101; pistol trigger → switch DIO3212 U3604 (sel tlmm 108) → SCAN or PWR_KEY; PWR key → PMK4450 KPD_PWR_N; reset key → RESIN |
| Display (default `xm91080_v4_boe`) | RST tlmm 92, TE tlmm 93 |
| Panel rails | `display_panel_avdd` tlmm 127, `avee` pm6450 gpio 1, `vddio` pm7250b gpio 11 |
| Scanner (`xenon`) | IRQ tlmm 60, TRIG tlmm 83, AIM tlmm 123, reset ioexp 0, power-on ioexp 7 |
| IrDA MCU N32G401 (`soho_irda`) | VCC EN tlmm 98, level shifter tlmm 21, wake tlmm 118, NRST tlmm 84, BOOT0 tlmm 38, BOOTMODE ioexp 10, VDD EN tlmm 86 |
| Charging inputs (`dl-acc`) | USB-C switch EN tlmm 82, wireless EN tlmm 81, USB-C detect tlmm 57, WLC detect tlmm 42, OTG EN tlmm 30, 5 V EN ioexp 9, NU1619 EN ioexp 15 |
| Cradle hall (`cradle_hall`) | trolley ioexp 8, cradle ioexp 14 |

TCA6416 pins (Linux index = pin):

| ioexp | Net | ioexp | Net |
| --- | --- | --- | --- |
| 0 | IMG_RESET_N | 8 | Trolley_DET |
| 1 | IMG_DIG_EN | 9 | IMG_5V_EN |
| 2 | NC | 10 | BOOTMODE (MCU) |
| 3 | IMG_ANA_EN | 11 | ILLUM_5V_EN |
| 4 | IMAGE_1V8_EN | 12 | NFC_MODE |
| 5 | ILLU_EN_FAR | 13 | TP_VDD_EN |
| 6 | ILLU_EN_NEAR | 14 | Cradle_DET |
| 7 | IMG_POWER_ON_CTRL | 15 | NU1619_EN_N |

## 7. DT vs schematic

| DT says | Schematic says |
| --- | --- |
| `fsa4480@42` on i2c-3, driver bound | No FSA4480 on soho |
| `st54spi_gpio` reset tlmm 48 | GPIO48 = scanner SPI clock. eSE reset is tlmm 41 (`stsafe_spi_gpio`, correct) |
| `gpio_keys` vol_up tlmm 53 | GPIO53 "SOHO not use" |
| `aw210xx_led@21` | AW21012 is the MVT part, not bound on DVT; AW2015A @0x64 is used |
| `display_panel_extvdd` (pm7250b gpio 12), `display_panel_ibb` | No consumer, not on schematic |
| CCI master 1 enabled | No front camera |
| `cam-sensor2` under CCI0 | Scanner wired to SPI + CSI1 |

## 8. Rebuild the data
```bash
adb exec-out cat /sys/firmware/fdt > fdt.dtb && dtc -I dtb -O dts -s fdt.dtb -o fdt.dts
adb shell 'for d in /sys/bus/i2c/devices/*-*; do echo "$(basename $d) drv=$(basename $(readlink $d/driver)) $(readlink -f $d/of_node)"; done'
adb shell 'for d in /sys/bus/spmi/devices/*-*; do echo "$(basename $d) $(basename $(readlink -f $d/of_node))"; done'
adb shell cat /sys/kernel/debug/pinctrl/f000000.pinctrl/pinmux-pins   # which driver owns each SoC GPIO (tlmm)
```
