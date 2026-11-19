---
id: 001
title: ESP32 IDF firmware with EspSleepManager fails to link on ESP-IDF v6.1
captured-on: 2026-11-19
doc-version: 1
status: open-defect
kind: defect
---

# Bug 001: ESP32 IDF firmware with EspSleepManager fails to link on ESP-IDF v6.1

## Symptom
Linking any ESP32 IDF firmware that uses `EspSleepManager` fails with `undefined reference to esp_sleep_config_gpio_isolate`.

## Suspected Cause
- ESP-IDF v6.1 compiles `esp_sleep_config_gpio_isolate` only under `CONFIG_ESP_SLEEP_GPIO_RESET_WORKAROUND || CONFIG_PM_SLP_DISABLE_GPIO` (`esp_hw_support/sleep_gpio.c:120`).
- `ESP_SLEEP_GPIO_RESET_WORKAROUND` defaults to `y` on every chip except the ESP32 and ESP32-S2 (`esp_hw_support/Kconfig:145`).
- `PM_SLP_DISABLE_GPIO` needs `FREERTOS_USE_TICKLESS_IDLE`, which our sdkconfig does not set.
- The library references the symbol unconditionally; `isolate_gpio: false` only skips the call at runtime, so the reference stays.

## Linked Artefact
- `crates/rustyfarian-esp-idf-power/src/esp_sleep.rs:503` (`finish`, call to `sys::esp_sleep_config_gpio_isolate`).
- ESP-IDF pin moved from v5.3.3 to v6.1 in `b0d9236`; released in 0.4.0 (`v0.4.0`).

## Reproduction Confidence
high

## Severity
high

## Environment
- ESP32 (`xtensa-esp32-espidf`), ESP-IDF v6.1, esp-idf-sys 0.38, rustyfarian-esp-idf-power 0.4.0.
- macOS host, `esp` toolchain, branch `bench-local-toml`.
- C3, S3 and C6 are unaffected by default, since their Kconfig default compiles the function.

## Expected Behaviour
An ESP32 firmware using `EspSleepManager` links, with or without `isolate_gpio`.

## Actual Behaviour
- The link step fails; `cargo check`, `just check-esp32` and `just verify` all pass, so no gate catches it.
- 0.4.0 shipped with the ESP32 IDF sleep path unusable.

## Reproduction Steps
1. `just bench-build idf_esp32_deep_sleep_gpio`
2. Read the linker error in the output: `undefined reference to 'esp_sleep_config_gpio_isolate'` from `EspSleepManager::configure`.
3. The `--anylow-multi` variant fails the same way; the hal twin links.

## Suggested Fix Area
- Gate the call in `esp_sleep.rs` on the esp-idf-sys cfg for either Kconfig option, and register it in `build.rs` with `cargo:rustc-check-cfg`.
- On the ESP32, either isolate the pads in the library or make `isolate_gpio: true` a documented no-op or error.
- Add an ESP32 IDF `build-example` link to a gate, so `cargo check` is no longer the only ESP32 IDF check.
- Re-run the Feather `sleep`, `anylow` and `ext1-wake` checks after the fix.

## Owner

## Links
- `docs/project-lore.md` → ESP-IDF tier — v5.3.3 to v6.1 API drift.
- `docs/ROADMAP.md` Near term: ESP-IDF v6.1 hardware pass.

## Session Log
- 2026-11-19 — Captured as a defect via /bug dialog (found by `just bench-build` during the Feather GPIO 4 move)
- 2026-11-19 — Fix landed (link): call gated on the relayed Kconfig cfgs, `ci-esp32` links, release gate runs `build-all-examples`; close after the Feather wake re-run on GPIO 4
