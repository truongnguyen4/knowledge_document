# SPI

## 1. Bit transfer logic

### Signals
```
                 byte 1 (request)               byte 2 (response)
                 
bit:      7   6   5   4   3   2   1   0   7   6   5   4   3   2   1   0

CS:   ‾‾\_________________________________________________________________/‾‾

SCLK: ____/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\_/‾\____

MOSI: ___/‾‾‾\_______/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾\___________________________________  master → slave
         ┗━━━━━━━━━━ REQUEST ━━━━━━━━━━━┛└─────────── dummy ────────────┘
         
MISO: ___/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾\___/‾‾‾‾‾‾‾‾‾‾‾‾‾‾‾\___  slave → master
         └──────────── junk ────────────┘┗━━━━━━━━━━ RESPONSE ━━━━━━━━━━┛
```

| Line | Direction | Role |
| --- | --- | --- |
| `CS` | master → slave | Chip select, one per slave, usually active-low<br>Master picks the slave with it<br>Stays active during the whole transaction<br>Inactive → slave puts `MISO` in tri-state |
| `SCLK` | master → slave | *When*: only the master generates it<br>Pulses at `speed_hz` tell the slave when to read each bit<br>Carries no data<br>Data is read **at a clock edge**<br>The clock can pause between bytes |
| `MOSI` | master → slave | *What*: data from the master<br>Each bit is a **held level** (high = 1, low = 0) for one clock period, not a pulse |
| `MISO` | slave → master | *What*: data from the slave<br>Same rule as `MOSI` |
| `IRQ` (optional) | slave → master | Extra GPIO, **not part of SPI**<br>Slave tells the master "response ready" or "I have data"<br>Needed because the slave cannot start a transfer |

- Each clock: 1 bit goes out on `MOSI` **and** 1 bit comes back on `MISO`, at the same time.
- Byte 1: master sends the request, slave sends junk (it has not received the request yet) → master discards it. Some chips send a status byte here instead (see datasheet).
- Between byte 1 and byte 2 (only slave needs time, e.g. an MCU): slave prepares the response, then raises `IRQ` → master starts byte 2.
- Byte 2: master sends dummy only to generate the clock, slave sends the response.
- Bytes sent = bytes received, always.
- Both directions carry real data only when they are independent (streaming, pipelining: send request N+1 while receiving response N).
  
=> Slave **can never** start a transfer (no clock without the master).

### CPOL / CPHA (SPI mode)
- **CPOL**: idle level of `SCLK` (0 = low, 1 = high).
- **CPHA**: sample on the 1st edge (0) or the 2nd edge (1).
- Data changes on one edge, is sampled on the other → the line has time to settle before sampling.

| CPOL | CPHA | Idle SCLK | Sample edge |
| --- | --- | --- | --- |
| 0 | 0 | low | rising |
| 0 | 1 | low | falling |
| 1 | 0 | high | falling |
| 1 | 1 | high | rising |

## 2. Waiting for the slave
SPI has no handshake; the slave datasheet defines how to wait:
- `No wait`: slave answers on the next clock
- `Fixed delay`: wait X µs, `CS` kept active
- `Sequential`: wait for the slave `IRQ` GPIO, then read
- `Pipelining`: send request N+1 while reading response N

**Sequential (default)**: request → wait `IRQ` → send dummy to receive the response
```
MOSI:  [ REQUEST ]                         [ dummy    ]
MISO:  [ junk    ]                         [ RESPONSE ]
                   slave prepares → IRQ ↑
```
- One request at a time: the next request waits until the response is read.
- Simple for both MCU firmware and driver.

**Pipelining**: the next request carries back the previous response
```
MOSI:  [ req A ]  [ req B  ]  [ req C  ]  [ dummy  ]
MISO:  [ junk  ]  [ resp A ]  [ resp B ]  [ resp C ]
```
- Fewer transfers (N + 1 instead of 2N), uses the `MISO` time that is otherwise junk.
- Hard to write on both sides (match response to request, first junk, extra last read, resync on error).
- Defined by the slave design (e.g. ADC12138), not by SPI. Use only when high performance is really needed.

## 3. Linux SPI API

### spi_transfer and spi_message
```
CS: ‾‾\____________________________________________________________/‾‾

      ┌─────────────────────── spi_message ────────────────────────┐
      │   ┌──── spi_transfer #1 ────┐┌──── spi_transfer #2 ────┐   │
      │   │ tx_buf = request        ││ tx_buf = NULL → dummy   │   │
      │   │ rx_buf = NULL  → junk   ││ rx_buf = buf → RESPONSE │   │
      │   └─────────────────────────┘└─────────────────────────┘   │
      └────────────────────────────────────────────────────────────┘
      sent as a whole by spi_sync / spi_async
```
- `spi_transfer`: one chunk of bytes; `tx_buf` goes out and `rx_buf` comes in **at the same time**.
  - `tx_buf = NULL` → zeros are sent (dummy);
  - `rx_buf = NULL` → received data is dropped (junk).
- `spi_message`: a list of transfers (`spi_message_add_tail`, order kept).

### spi_sync vs spi_async
Same bus behavior; the difference is whether the calling thread waits.

|  | `spi_sync` | `spi_async` |
| --- | --- | --- |
| Returns | When the message is done | Immediately, message queued |
| Done notification | Return value | `complete()` callback |
| Context | Must be able to sleep (thread) | Anywhere, including IRQ handler |

- Default: `spi_sync` + `completion` (or threaded IRQ + `spi_sync`) for MCU request/response.
