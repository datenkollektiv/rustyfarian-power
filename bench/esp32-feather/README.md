# Bench — Adafruit ESP32 Feather V2

- Console on UART0 through the on-board USB bridge, so the port stays up through deep sleep.
- The wake checks use A5 (GPIO4), the pogo-set button pin (rustyfarian-ci `conventions/pogo.md`); A1 (GPIO25) is the 5V pogo, so keep jumpers off it.
- The jumper wire for `ext1-wake` goes from A5 (GPIO4) to **3V3**, never to 5V/USB; for `anylow` the same wire goes to **GND**.
- A5 carries no external pull resistor: an external pull-up keeps the default build awake, and a pull-down defeats the `anylow` pull-up.
- A B3F on the button pogo (A5 to GND) can replace the `anylow` wire.
- On a rig with a B3F on A5, don't press it during `ext1-wake`: the jumper puts 3V3 on the same pin; a 1 kΩ resistor as the jumper makes a press harmless.
- Meter and board must read the same net at the same moment: BAT and GND header pins with USB in, while the board prints (a pack metered unplugged rests about 150 mV lower).

| Check          | Examples                                   | Wiring                              | A pass proves                                                                  |
|:---------------|:-------------------------------------------|:------------------------------------|:-------------------------------------------------------------------------------|
| `battery`      | `{hal,idf}_esp32_battery`                  | LiPo on JST-PH; meter on BAT/GND    | a `Battery:` line; attended: meter within 100 mV of the printed mV             |
| `sleep`        | `{hal,idf}_esp32_deep_sleep_gpio`          | none (GPIO4 internal pull-down)     | two timer wakes, no `UartBusy`, no `Ext1`; `rtc_us` ≥ 10 s after a wake        |
| `retention`    | `hal_esp32_rtc_retention`                  | none                                | two `RET reset=DeepSleep wake=Timer load=ok` lines, no `load=err`              |
| `anylow`       | `{hal,idf}_esp32_deep_sleep_gpio--anylow`   | jumper A5 to GND, moved by hand     | quiet: timer only, pull-up holds; wire: `Ext1` bit 4, held `Rejected`, timer  |
| `anylow-multi` | `{hal,idf}_esp32_deep_sleep_gpio--anylow-multi` | none                            | `try_sleep failed: … kind=Unsupported`, then the fallback timer wake           |
| `ext1-wake`    | `{hal,idf}_esp32_deep_sleep_gpio`          | jumper A5 to 3V3, moved by hand     | `Ext1` bit 4 wake; held pin `Rejected` 20+ times; timer wake after release    |

The wire steps of `anylow` and `ext1-wake` start at once (no Enter); each expects a fresh wake, so earlier lines cannot satisfy it.

```shell
just bench esp32-feather
```

## If it hangs

- `battery` must be judged with a cell fitted; the no-battery reading on USB is not a failure (`docs/project-lore.md` → Hardware — Adafruit ESP32 Feather V2).
- `idf_esp32_battery` prints one reading per boot, then deep-sleeps 60 s; the attended step sees the boot reading, so the single line counts.
- Ctrl-C ends a run; it is recorded as `aborted`.

## Open

- Charging status: the stock Feather V2 has no charge-status GPIO (`docs/project-lore.md` → Hardware — Adafruit ESP32 Feather V2).
