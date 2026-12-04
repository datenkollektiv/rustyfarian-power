# Bench — ESP32-C3 SuperMini

Console on the C3's native USB-Serial-JTAG only: the port drops in deep sleep and comes back about 2.5 s after each wake.
The checks therefore run the bench variant `usb` of each example, which stays awake 6 s and repeats its lines at 3 s and 5 s.
This is the C3 of the remote bench host, so the checks run there with `just bench-submit` (see [../README.md](../README.md#remote-bench)).

| Check       | Examples                             | Wiring | A pass proves                                                                                   |
|:------------|:-------------------------------------|:-------|:------------------------------------------------------------------------------------------------|
| `retention` | `{hal,idf}_c3_rtc_retention--usb`    | none   | two timer wakes with a new `boots` count each and `load=ok`, no `load=err` on a wake            |

```shell
just bench-submit c3-supermini hal_c3_rtc_retention--usb
just bench-submit c3-supermini idf_c3_rtc_retention--usb
```

## If it hangs

- `boot:0x5 (DOWNLOAD(USB/UART0/1))` after the flash, with "Board is in download mode and stays there across resets": the SuperMini is parked in download mode (`docs/project-lore.md` → Bench tooling — ESP32-C3 SuperMini); unplug and replug it without BOOT, and do not probe it before the next job.
- `flash failed` with `Error while connecting to device ... No such file or directory` right after `Detected esp32c3`: the firmware of the previous job is still deep-sleep cycling, and the USB port vanished between detection and flashing; submit again (`--no-build` reuses the image).
- The first `RET` line after flashing the other tier reads `load=err:Magic`: the other tier's record does not match, so a new session starts; only the wake lines are judged.
