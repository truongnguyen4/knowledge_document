# Vendor VHAL over CAN (AAOS, Raspberry Pi 4)

Code: `hardware/interfaces/automotive/vehicle/aidl/impl/current/vendor/`

![overview](resources/vhal_practical_overview.png)
![rx flow](resources/vhal_can_rx_flow.png)

## Components

| File | Role |
| --- | --- |
| `VendorVehicleHardware` | Subclass of `FakeVehicleHardware`. Owns CAN, RX queue + processing thread, writes `mServerSidePropStore` |
| `TxRxHandler` | SocketCAN raw socket on `vcan0`: `initialize()`, `sendFrame()`, RX thread (epoll + eventfd stop) |
| `SignalConverter` | Stateless: qualifier converter (status) + value converter (value) |
| `Definitions.h` | Table structs: `CanMessage`, `CanSignal`, `RxMapping`, `TxMapping`, converters |
| `CanDbTable.cpp` | **Generated**, do not edit by hand |
| `tools/dbc2cpp.py` | DBC + mapping JSON → `CanDbTable.cpp` |
| `dbc/aaos_vhal.dbc` | Bus definition: messages and signals only, no VHAL knowledge |
| `dbc/aaos_vhal_mapping.json` | signal → (prop, area), converters, qualifiers, e2e |
| `config/VendorHvacProperties.json` | Property config override → `/vendor/etc/automotive/vhaloverride/` (`forceOverride = true`) |

## CAN frame

| | Classic CAN | CAN FD |
| --- | --- | --- |
| struct / size | `can_frame` / `CAN_MTU` = 16 | `canfd_frame` / `CANFD_MTU` = 72 |
| payload | 0..8 bytes | 0..8, 12, 16, 20, 24, 32, 48, 64 bytes |
| RTR | yes | no |
| flags | - | `CANFD_BRS` (fast data phase), `CANFD_ESI`, `CANFD_FDF` |

- **ID width and CAN vs CAN FD are independent**, which gives 4 frame types.
- `can_id` (32-bit): `bit31 EFF | bit30 RTR | bit29 ERR | bit28..0 ID`.
  - EFF = 0: 11-bit ID, max `0x7FF` (`CAN_SFF_MASK`).
  - EFF = 1: 29-bit ID, max `0x1FFFFFFF` (`CAN_EFF_MASK`).
- 29-bit (J1939 style): `Priority(3) | EDP | DP | PF(8) | PS(8) | SA(8)`, e.g. `0x18F00A10`.
- **The size given to `send()`/`recv()` is the struct size (16 / 72), not the payload length.** The kernel uses it to tell CAN from CAN FD. The bus payload is `len`.
- A CAN FD socket needs `setsockopt(CAN_RAW_FD_FRAMES)`. The interface needs MTU 72.

```sh
adb shell ip link add dev vcan0 type vcan 
adb shell ip link set vcan0 mtu 72
adb shell ip link set up vcan0
adb shell cansend vcan0 0F3#338001B2          # 11-bit (3 hex digits)
adb shell cansend vcan0 18F00A10#C701...      # 29-bit (8 hex digits)
adb shell cansend vcan0 320##1<128 hex>       # CAN FD, flags 1 = BRS
adb shellcandump -tA vcan0
```

## DBC cheat sheet

```
BO_ 2565868048 BMS_BatteryStatus: 8 BMS
 SG_ PackCurrent : 32|16@1- (0.1,0) [-1000|1000] "A" AAOS_VHAL
BA_ "VFrameFormat" BO_ 2565868048 1;
```

| Token | Meaning |
| --- | --- |
| `2565868048` | `0x98F00A10` = `0x80000000 \| 0x18F00A10`: bit31 = extended (same bit as `CAN_EFF_FLAG`) |
| `8` | payload bytes → `dlc` |
| `BMS` / `AAOS_VHAL` | transmitter / receiver node |
| `32\|16` | start bit \| bit length |
| `@1` / `@0` | Intel (little-endian), start = **LSB** / Motorola (big-endian), start = **MSB** (sawtooth numbering) |
| `+` / `-` | unsigned / signed (two's complement) |
| `(0.1,0)` | factor, offset: `phys = raw × factor + offset` |
| `[min\|max]`, `"unit"` | documentation only, not used by decode |
| `VFrameFormat` | 0 StandardCAN, 1 ExtendedCAN, 14 StandardCAN_FD, 15 ExtendedCAN_FD → `isCanFd` |
| `GenMsgCycleTime` | → `cycleTimeMs` (0 = event) |

## Converters

| Kind | Type | Formula | Note |
| --- | --- | --- | --- |
| Qualifier | `none` | → AVAILABLE | |
| Qualifier | `statusTable` | raw(valid signal) → status | Required: DBC `1 = valid` ≠ AIDL status values |
| Value | `none` | phys | With `extraInputs`: one `*_VEC` element per signal (e.g. `WHEEL_TICK`) |
| Value | `table` | raw → enum (int32) | Uses **raw**, not phys. Values unique (reversible for TX). No extras |
| Value | `linear` | `phys × phys(extras…) × scale + offset` | Unit conversion (km/h → m/s), or derived quantity (A × V × 1000 → mW) |

- The DBC step `raw × factor + offset` always runs. It is **not** the `linear` converter.

## Mapping JSON

```json
"messages": {
  "<DBC message>": {
    "e2e":        { "counter": "...", "checksum": "...", "algorithm": "xor8" },
    "qualifiers": [ { "signal": "X_Valid", "converter": "<statusTable>" } ],
    "rx": [ { "signal", "prop", "area", ["valid"], ["converter"], ["extraInputs"] } ],
    "tx": [ { "signal", "prop", "area", "statusSignal", ["converter"] } ]
  }
}
```

## Build / test

```sh
adb shell cmd car_service get-property-value HVAC_FAN_SPEED 0x1
adb shell cmd car_service set-property-value HVAC_FAN_SPEED 0x1 3
adb shell dumpsys android.hardware.automotive.vehicle.IVehicle/default --get <PROP>
adb shell dumpsys android.hardware.automotive.vehicle.IVehicle/default --set <PROP> -i 64
```


