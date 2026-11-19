---
gate: hardware
gate-note: B3F, protected LiPo on the BAT pads, Schottky, VBUS-cut adapter and rail parts wired on the XIAO
desk-work: available
---

# Feature: XIAO ESP32-C6 Bench v1

Bench board `c6-xiao`: a Seeed XIAO ESP32-C6 on native USB-Serial-JTAG, next to a later `c6` DevKitC-1.
It proves the C6 sleep, retention, battery and charging paths on hardware, including a 2-pin charging dock.
It carries no Pogo Set table (rustyfarian-ci `conventions/pogo.md`): GPIO 0–2 are its only ADC1 wake pins, so this table is its wiring.
The dock and the switched rail follow that convention's *Charging Dock* and *Switched Supply* rules (P06, P07).

## Wiring
| Pin | GPIO | Connection | Phase |
|:--|:--|:--|:--|
| D0 | 0 | battery divider: 200 kΩ from BAT+, 200 kΩ to GND | battery |
| D1 | 1 | dock detect: 100 kΩ from `5V`, 150 kΩ to GND | dock |
| D2 | 2 | B3F to 3V3 (diagonal legs), 10 kΩ to GND | ext1-wake |
| D3 | 21 | WS2812 DIN; LED powered from the switched rail | add-ons |
| D4 / D5 | 22 / 23 | I2C SDA / SCL; OLED powered from the switched rail | add-ons |
| D6 / D7 | 16 / 17 | free, reserved as UART0 fallback console | — |
| D8 | 19 | rail gate: P-MOSFET gate, 100 kΩ pull-up to 3V3 | add-ons |
| BAT± | — | protected 3.7 V LiPo pigtail, polarity metered first | battery |
| `5V` | — | dock stand-in: PPK2 source 5.0 V through a Schottky | dock |

## Decisions
| Decision | Reason | Rejected Alternative |
|---:|:--|:--|
| Board key `c6-xiao` next to a later `c6` | The DevKitC-1 stays planned with its bridge console | XIAO replaces the DevKitC-1 |
| Lines via `esp_rom_printf` at 3 s and 5 s of a 6 s awake window | USB-Serial-JTAG drops in sleep (lore, `s3/sleep` pattern) | Boot-time `println!` |
| B3F on D2 as the EXT1 source | Tap and hold are repeatable; a hold judges guard `Never` (ADR-004) | Jumper wire; HC-SR501 PIR |
| Dock stand-in is the PPK2 in source mode via a Schottky | Logs the charge current; the Schottky matches the product | Unlogged bench supply |
| USB through a VBUS-cut adapter in dock runs | `5V` is VBUS with no diode, so a higher dock back-feeds the Mac | Schottky alone with USB powered |
| Add-ons on a P-MOSFET rail, gate pulled up | A released pad in deep sleep means rail off, no pad hold | Plain 3V3; held gate pin |
| Dock detect on LP pin GPIO1 | Readable awake and usable as an EXT1 wake on insertion | Non-LP pin, polled only |
| `c6-xiao` is the C6 power rig, the `c6` DevKitC-1 the C6 pogo rig | Battery sense and dock detect take two of the three ADC1 wake pins | Full set, no battery sense |
| No second XIAO rig yet | Add one (`c6-xiao-<rig>`) once a check needs XIAO power and pogos at once | Second XIAO for the pogo set now |

## Constraints
- Every pad is 3.3 V only: never route `5V` or a 5 V-pulled module line to a GPIO.
- The OLED and WS2812 run from the switched 3.3 V rail, so module I2C pull-ups never reach 5 V.
- The BAT pads have no documented reverse-polarity protection, so meter every pack before connecting.
- The SGM40567 charges at 120 mA to 4.2 V with no over-discharge cutoff, so use protected 3.7 V cells only.
- `5V` is wired straight to USB-C VBUS, so never power it with USB connected unless VBUS is cut or a powered hub sits between.
- The dock-detect divider sees any external power, so USB alone also reads as docked.
- C6 EXT1 pins have no internal pulls in deep sleep, so every wake pin needs an external pull.
- The rig's 4.7 kΩ I2C pull-ups go to the switched rail, never to always-on 3V3 (Pogo Set P06).
- I2C and WS2812 pins must carry no pull-ups in deep sleep, or they back-power the switched-off add-ons.
- The C6 examples must keep working on the DevKitC-1 bridge console too.
- The rig stays fully wired between checks (rustyfarian-ci `conventions/bench.md` → Rigs); only noisy parts plug in for attended runs.

## Open Questions
- [ ] Does the C6 USB-Serial-JTAG enumerate with VBUS cut?
- [ ] Does `5V` read 0 V on battery only, as Seeed states?
- [ ] Does inserting or pulling the dock reset the board across the power-path switchover?
- [ ] Does the C6 hardware reject a held EXT1 pin, confirming guard `Never`?
- [ ] Is IDF `println!` swallowed on the C6 console as on the S3?
- [ ] Which Schottky (drop at 300 mA) and P-MOSFET (threshold well under 3.3 V) parts?
- [ ] Does the battery divider need a metered calibration pair like the Heltec?
- [ ] Does the C6 LP pull-up hold through deep sleep on either tier (B3F to GND, internal pull only, `AnyLow`)?
- [ ] Should the B3F move to the Pogo Set button wiring (to GND, 10 kΩ to 3V3, `AnyLow`), which needs an `AnyLow` C6 variant?
- [ ] The C6 examples break Pogo Set P03 and P05 (5 V PIR on GPIO 2, not the GPIO 4 button): fix with the DevKitC-1 pass?

## State
- [ ] Smoke: `hal_c6_deep_sleep_gpio` flashes and prints on USB; MAC in `bench.local.toml`
- [ ] C6 examples readable on USB-Serial-JTAG on both tiers; docs name both boards
- [ ] `bench/c6-xiao/`: `retention`, `sleep` (unattended), `ext1-wake` (attended)
- [ ] Battery: pigtail, divider, `BatteryConfig` preset, `battery` check
- [ ] Dock: charge current, no reset on insert or pull, dock detect and wake
- [ ] Add-ons: rail off in deep sleep, PPK2 deep-sleep figure with add-ons fitted
- [ ] Lore entry for `5V` as VBUS without a diode; README row with the last full pass
