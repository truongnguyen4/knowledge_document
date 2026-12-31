# Soho power rails

Source: MB DVT schematic `ST7768A_SCH_MB_V3_20250708_FINAL_Update.pdf`, sheets 18-53 (no power-tree PDF exists for the device). Picture: `soho_power_tree.drawio`.
`[n]` = schematic sheet where the rail is used. "option" = the schematic offers another source; the BOM decides which is fitted.

## 1. Root
| Rail | Source | Loads |
| --- | --- | --- |
| VUSB_C | Type-C J106 (SUB board) | OVP KTS1675 U4902 (17 V) → CG_IN |
| WIRELESS_9V | Wireless RX NU1619 U2702 | PMOS Q2701/Q2702 → CG_IN |
| CG_IN | one of the two above (MOSFET logic: GPIO81 WC_EN_N, 57 VUSBC_DET, 82 USBC_SW_EN, 30 USBC_OTG_EN) | PM7250B charger input |
| VBATT | Main battery pack (SUB board, gauge bq27750 inside) | PM7250B BAT (charge in, discharge out) |
| VPH_PWR | PM7250B U2601 (follows battery) | All PM4450 bucks + L24-L28, PM4450C VIN_3..7, PM8010 VIN_3..7, all external regulators, direct loads below |

Direct VPH_PWR loads: smart PA WSA8830 (U3402), flash driver AW36515 (U3701), LCM bias AW37501, backlight AW99703, WCN6856, WCD9370.

## 2. PM4450 (U1901) bucks - DT `pm6450`, rpmh `smpbN`
| Rail | Loads |
| --- | --- |
| S1B, S2B, S3B+S4B ≈0.82 V | SoC core: VDD_MODEM, VDD_MX, VDD_A_APC (CPU) [12,13] |
| S5B 0.824 V | SoC [13,14] |
| S6B 0.952 V | L1B/L2B input, PM4450C VIN_1_2, SoC [13,22,23,25] |
| S7B 1.112 V | L3-L7, L9-L11 input, uMCP, WCN6856 [14,16,22,23,65] |
| S8B 1.352 V | L8, L12-L17 input, PM8010 VIN_1_2, WCN6856 [22,32,64,65,66] |
| S9B 1.872 V | L18-L23 input, VREG_1P8_SYS, WCN6856 [19,22,64,65,66] |

## 3. PM4450 (U1901) LDOs - rpmh `ldobN`
| Rail | Input | Loads [sheet] |
| --- | --- | --- |
| L1B 0.504 V | S6B | LPDDR4X VDDQ / EBI [6,13,16] |
| L2B 0.824 V | S6B | SoC LPI_CX [14] |
| L3B, L4B | S7B | not used |
| L5B 0.88 V | S7B | SoC MIPI / PHY [12,13] |
| L7B 0.912 V | S7B | SoC USB PHY [13] |
| L8B 0.824 V | S8B | SoC LPI_MX [14] |
| L11B 0.752 V | S7B | SoC WCSS_CX [13] |
| L13B 1.2 V | S8B | UFS VCCQ, SoC PX10 [14,16] |
| L14B 1.3 V | S8B | SoC WLAN ADC/DAC [13] |
| L15B | S8B | not used |
| L16B 1.2 V | S8B | SoC MIPI 1.2 V [12,13] |
| L17B 1.2 V | S8B | SoC PX11, PMK4450 [18] |
| L19B 1.8 V | S9B | UFS VCCQ2 [16] |
| L20B 1.8 V | S9B | Codec WCD9370 buck [28] |
| **L21B 1.8 V** | S9B | Main 1.8 V IO rail: LPDDR4X VDD1, SoC PX0/3/7, IO expander, IMU, compass, SAR, NFC, eSE, smart PA, TOF/baro, IrDA, scanner VIO (switch, ioexp 4), WCN6856, pull-ups. Used on ~20 sheets |
| L22B | S9B | not used |
| L23B 1.8 V | S9B | SoC USB HS, QFPROM, WCN [13,23] |
| L24B 2.96 V | VPH_PWR | SD card, not used on soho |
| L25B 3.072 V | VPH_PWR | SoC USB HS 3.1 V [13,23,26] |
| L26B / L27B 1.808 V | VPH_PWR | SoC PX5 / PX6 [14,23] |
| L28B 2.96 V | VPH_PWR | SoC PX2 [23] |

## 4. Other PMICs
| Chip | Input | Rails → loads |
| --- | --- | --- |
| PM4450C U2501 (DT `pm8010`, rpmh `ldoeN`) | VIN_1_2: S6B, VIN_3..7: VPH_PWR, IO: 1P8_SYS | L2E 1.05 V → rear cam (option) [30]; L3E 2.8 V → mic (option) [48]; L4E 3.3 V → touch (option) [29]; L5E 2.952 V → UFS VCC [16]; L6E 3.0 V → TOF FPC [51]; L7E 1.8 V → pull-ups, LCD IOVDD (option) [9,29] |
| PM8010 U3201 (DT `pm8010m`, I2C 0x08/0x09) | VIN_1_2: S8B, VIN_3..7: VPH_PWR, IO: 1P8_SYS | L1 rear DVDD 1.2 V, L3 AVDD 2.8 V, L5 IOVDD 1.8 V, L7 AF 2.8 V. L2 / L6 = front camera (not fitted). L4 → scanner page (option) |
| PMK4450 U1801 (DT `pmk8350`) | L17B, 1P8_SYS, RTC coin cell | No rail out. Clocks: LN_BB_CLK1 SoC, CLK2 NFC, CLK3 WCN, SLEEP_CLK. PON: PWR key, RESIN, PS_HOLD |

## 5. External regulators (fed by VPH_PWR unless noted)
| Chip | Output | EN | Loads |
| --- | --- | --- | --- |
| U4204 SGM62110 (buck-boost, I2C 0x75) | DC_3P3V_SYS 2.5 A | PM7250B gpio 5 | Load switches below, RGB LED |
| U3501 SGM66055 (boost) | SYS_5V | ioexp 9 | Scanner illumination, NU1619 5 V (U2703) |
| U2902 AW37501 (LCM bias) | ±AVDD/AVEE 5 V | tlmm 127, pm6450 gpio 1 | LCM |
| U2901 AW99703 (backlight) | LCD_LED_A | pm6450 gpio 6/7 | LCM backlight |
| U2904 WR0332M-18 (LDO) | LCD_IOVDD_1V8 (option: L7E via R2949) | pm7250b gpio 11 | LCM |
| U2905 WR0332M-33 (LDO) | TS_VDD_3V3 (options: L4E via R2938, U2906 from DC_3P3V_SYS) | ioexp 13 | Touch |
| U4600 TPS61178 (boost) | NFC TX supply | tlmm 106 | PN7221 |
| U4801 WR0332M-18 (LDO) | DMIC1_VDD 1.8 V (options: L3E, WCD MIC_BIAS1) | tlmm 59 | Digital mic |
| U4101 WL2815D30 (LDO) | RTC_VCOIN | | RTC backup cell |

Load switches DIO7290:
| Switch | In → out | EN | Load |
| --- | --- | --- | --- |
| U3507-U3510 * | SYS_5V → 5 V illumination; DC_3P3V_SYS → VCC_ANA_3V3, VDD_DIG_3V3; L21B → VDD_SCAN_1V8 | ioexp 11, 3, 1, 4 | Scanner J3501 |
| U5101 | DC_3P3V_SYS → VCC_TOF_3V3 | tlmm 7 | TOF |
| U5302 | DC_3P3V_SYS → VDD_MCU | tlmm 86 | IrDA MCU N32G401 |
| U5305 | DC_3P3V_SYS → VCC_IRDA_3V3 | tlmm 98 | IrDA transceiver |
| U2906 | DC_3P3V_SYS → TS_VDD_3V3 (option) | ioexp 13 | Touch |
| U2703 | SYS_5V → NU1619 V5V | tlmm 100 | Wireless RX |
| U3308 | ? | tlmm 8 (RLED_SW) | RGB LED page, input not read |

\* Which of U3507-U3510 switches which rail is not confirmed.

## 6. Find a rail in Linux
```bash
cat /sys/kernel/debug/regulator/regulator_summary
for f in $(find /proc/device-tree/ -name qcom,resource-name); do echo "$(cat $f) ${f%/*}"; done | grep ldob21
```
- rpmh names: `smpbN` / `ldobN` = PM4450, `ldoeN` = PM4450C. PM8010 is on I2C (`pm8010m_lN`).
- Same trap as tomcat: node `ldob5` has `regulator-name = "pm6450_l4"`. Always check `qcom,resource-name`.
- Live on soho: `pm6450_l21` 3 users; display, touch and the 4 scanner rails enabled; `pm8010m_l1/l3/l5/l7` = rear camera.
