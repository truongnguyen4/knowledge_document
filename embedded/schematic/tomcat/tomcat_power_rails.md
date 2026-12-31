# Tomcat power rails

Source: `Tomcat_PowerTree_20250327.pdf`. Picture: `tomcat_power_tree.drawio` (overview), `tomcat_power_tree_detail.drawio` (full).
Current = max current of the regulator, as written in the document.

## 1. Root
| Rail | Source | Loads |
| --- | --- | --- |
| CG_IN | Type-C / DC_POGO / VBUS_POGO via OVP U4902 / U4901 / U4903, wireless pad via PMOS Q2701/2 | PM7250B USB_IN |
| VBATT | Main battery J3601 | PM7250B BAT |
| VPH_PWR | PM7250B U2601 (3.4-4.4 V, follows battery) | All PMIC bucks, PM4450 L24-L28, PM4450C VIN_3..7, PM8010 VIN_3..7, all external regulators, direct loads below |

Direct VPH_PWR loads: speaker PA WSA8830 (U3402), flash LED AW36423, codec WCD9370 mic bias, NFC PN7161 VBAT (via R4604), RGB LED D3301.

## 2. PM4450 (U1901) bucks - DT `pm6450`, rpmh `smpbN`
| Rail | Current | Loads |
| --- | --- | --- |
| S1B 0.752 V | 4500 mA | SoC VDD_MODEM |
| S2B 0.824 V | 4500 mA | SoC VDD_MX |
| S3B + S4B 0.752 V * | 9000 mA | SoC VDD_A_APC (CPU cores) |
| S5B 0.824 V | 4500 mA | no load drawn |
| S6B 0.952 V | 4500 mA | PM4450 L1/L2 input, PM4450C VIN_1_2 |
| S7B 1.112 V | 3500 mA | LPDDR4X VDDQ, WCN6856 PMU (AON, CX, MX, VDD09_RFA) |
| S8B 1.352 V | 4000 mA | PM4450 L8, L12-L17 input; PM8010 VIN_1_2; WCN6856 VDD13 RFA / PCIe |
| S9B 1.872 V | 3500 mA | PM4450 L18-L23 input, VREG_1P8_SYS; WCN6856 VDD19 RFA / PCIe |

\* The document names it S4B_0P752 at the PMIC and S3B_S4B_0P824 at the SoC.

## 3. PM4450 (U1901) LDOs - rpmh `ldobN`
| Rail | Input | Current | Loads |
| --- | --- | --- | --- |
| L1B 0.504 V | S6B | 1200 mA | LPDDR4X VDD2 |
| L2B 0.824 V | S6B | 600 mA | SoC VDD_CX_LPI |
| L3B 0.904 V | S3A * | 1200 mA | not used |
| L4B 0.8 V (SDR_VDDCX) | S3A * | 1200 mA | SDR435 VDD_CX |
| L5B 0.88 V | S3A * | 1200 mA | SoC CSI / DSI / QREFS / QLINK / UFS PHY 0.9 V |
| L6B 0.824 V | S3A * | 600 mA | no load drawn |
| L7B 0.912 V | S3A * | 300 mA | no load drawn |
| L8B 0.824 V | S8B | 300 mA | SoC VDD_MX_LPI (L9B drawn dashed into it) |
| L9B | S3A * | 300 mA | dashed to L8B |
| L10B 0.88 V | S3A * | 300 mA | SDR435 VDD_MX, PHY, VDDAL_* |
| L11B 0.752 V | S3A * | 300 mA | not used |
| L12B 1.2 V | S8B | 1200 mA | SDR435 VDDAM_* |
| L13B 1.2 V | S8B | 1200 mA | SoC VDD_PX10, VDD_A_WCSS_ADCDAC |
| L14B 1.3 V | S8B | 600 mA | not used |
| L15B 1.2 V | S8B | 600 mA | not used |
| L16B 1.2 V | S8B | 300 mA | SoC QLINK / QREFD / CSI / UFS 1.2 V |
| L17B 1.2 V | S8B | 300 mA | PMK4450 VDD_ACTIVE |
| L18B 1.776 V | S9B | 600 mA | SDR435 VDDAH_* |
| L19B 1.8 V | S9B | 600 mA | UFS VCCQ |
| L20B 1.8 V | S9B | 600 mA | codec WCD9370 VDD_BUCK |
| L21B 1.8 V | S9B | 600 mA | LPDDR4X VDD1, SoC VDD_PX3, WCN6856 VDD18_IO, codec VDD_PX / TXRX, 4 sensors, scanner 1.8 V (via U3510) |
| L22B 1.8 V | S9B | 300 mA | WCN6856 VDD18_PX |
| L23B 1.8 V | S9B | 150 mA | SoC VDD_QFPROM, VDD_A_UFS_0_1P8 |
| L24B 2.96 V | VPH_PWR | 600 mA | SD / SIM J4001 |
| L25B 3.072 V | VPH_PWR | 150 mA | SoC VDD_A_UFS_0_3P1 |
| L26B 1.808 V | VPH_PWR | 150 mA | SoC VDD_PX5, SD / SIM |
| L27B 1.808 V | not named | 150 mA | SoC VDD_PX6, SD / SIM, eSIM U4001 (WWAN only) |
| L28B 2.96 V | VPH_PWR | 150 mA | SoC VDD_PX2 |

\* The document writes the input as `VREG_S3A_1P112`, but there is no PMIC A. Typo, not resolved.

## 4. Other PMICs
| Chip | Rails | Input | Loads |
| --- | --- | --- | --- |
| PM4450C U2501 (DT `pm8010`, rpmh `ldoeN`) | L1E 0.808 V, L2E 1.05 V, L3E 2.8 V, L4E 3.3 / 3.0 V (listed twice), L5E 2.952 V, L6E 3.0 V, L7E 3.304 V | S6B (L1, L2), VPH_PWR (L3-L7), 1P8_SYS (IO) | L5E: UFS VCC. L7E: option for panel IOVDD. Others: no load drawn |
| PM8010 U3201 (DT `pm8010m`, I2C) | LDO1-LDO7 | VIN_1_2: S8B, VIN_3..7: VPH_PWR, VDD_IO: 1P8_SYS (MB schematic p.30; power tree does not draw it) | rear cam: LDO1, 3, 5, 7. Front cam: LDO2, 5, 6. Scanner: LDO4 |
| PMK4450 U1801 (DT `pmk8350`) | no rails out | L17B, 1P8_SYS, coin cell | Gives clocks, not power: LN_BB_CLK1 19.2 MHz (SoC CXO), LN_BB_CLK2 (NFC), LN_BB_CLK3 (WLAN XO), RFCLK1 (SDR XO), SLEEP_CLK 32 kHz. Also power key / reset (PON), RTC (MB schematic p.17) |

## 5. External regulators (all fed by VPH_PWR unless noted)
| Chip | Output | Loads |
| --- | --- | --- |
| U2901 AW99703 (backlight) | LCD_LED_A 22 V 40 mA | Panel J2901 |
| U2902 AW37501 (LCM bias) | LCD_CON_AVDD / AVEE ±5.4 V 100 mA | Panel J2901 |
| U2904 ET52518 (LDO) | LCD_IOVDD_1V8 100 mA (option: L7E) | Panel J2901 |
| U2905 ET52533 (LDO) | TS_VDD_3V3 100 mA | Touch J2901 |
| TPS61256 (boost) | NFC_VOUT | NFC PN7161 VDD |
| U3501 SGM66055 (boost) | SYS_5V | U3507 → SCAN_VCC5V_ILLUM 1.5 A; POGO OTG (VBUS_POGO 5 V) |
| U4204 SGM62110 (buck) | DC_3P3V_SYS | U3507 → VCC_ANA_3V3, U3509 → VDD_DIG_3V3, U3510 → CC_VPWR (CC OVP U5002), SPDT U5001, RGB LED D3301 |
| U3510 DIO7290 (load switch) | VDD_SCAN_1V8 | Scanner J3501. Input: L21B and VCAMD_DOVDD_1P8 |
| U3307 DIO7290 (load switch) | AW2015A_VBAT | RGB driver AW2015 → LED D3307 |
| U7200 DIO7290 (load switch) | VPH_PWR switched | RFID SIM3600 J7200 |
| U4401 ET52518 (LDO) | ALSPS_VDD_1P8 200 mA | STK33562 VLEDA |

The document reuses some U-numbers (U3507, U3510, U4401, U5001).

## 6. Find a rail in Linux
```bash
cat /sys/kernel/debug/regulator/regulator_summary    # Linux name, use count, voltage
for f in $(find /proc/device-tree/ -name qcom,resource-name); do echo "$(cat $f) ${f%/*}"; done | grep ldob21   # rpmh name -> DT node
```
- rpmh resource names: `smpbN` / `ldobN` = PM4450, `ldoeN` = PM4450C.
- DT labels can differ from the rail number. Example: the label `pm6450_l4` is `ldob5` (L5B). Always check `qcom,resource-name`.
