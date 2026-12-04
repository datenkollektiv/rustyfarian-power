# AGENTS.md

> Fast-path operating guide for AI coding agents on this project.
> Prefer repository truth over assumptions — check the files referenced below.

## Project Overview

Rustyfarian Power is a Rust workspace for battery monitoring and power management on ESP32 microcontrollers, targeting the Heltec WiFi LoRa 32 V3 (ESP32-S3), Adafruit ESP32 Feather V2, ESP32-C3-DevKitM-1 and the CrowPanel 1.28" ESP32-S3.
It is built for low-power firmware loops: read battery state, decide whether to transmit, enter deep sleep, repeat.

## Architecture

Three-crate Cargo workspace (`members = ["crates/*"]`, `default-members` excludes the esp-hal tier), split by **crate boundaries** — not feature flags.
The pure/hardware separation is what lets the core build and test on the host with no ESP toolchain.

**`crates/stoker`** — platform-agnostic core, host-buildable, `#![no_std]` and allocation-free; depends on `critical-section` (the firmware must link exactly one provider, ADR-003 point 5) and `embedded-hal` 1.0:
- `lib.rs` — `BatteryMonitor` trait, `PowerSource`, `BatteryStatus`, `NoopBatteryMonitor`, `average_mv()`
- `config.rs` — `BatteryConfig` with board presets (`heltec_v3()`, `adafruit_feather_v2()`) and `evaluate_reading()` — all voltage/percentage logic
- `sleep.rs` — `SleepManager` (associated `type Error`) + `WakeCauseSource` traits, `WakeCause`/`WakeSource` enums, `SleepError`, `validate_*` fns, `NoopSleepManager`
- `sleep/attempt.rs` — `SleepAttemptMachine` (rung-3 sans-IO machine, ADR-004), `ChipPolicy` guard table, `drive()` over the hidden `SleepAttemptPort`
- `sleep/arm.rs` — `arm_transactionally()` over the hidden `WakeArmOps`: ordered wake arming with best-effort rollback
- `charging.rs` — `ChargingMonitor` trait, `ChargingState`, `classify_charging()`, generic `GpioChargingMonitor` (rung 1), `NoopChargingMonitor`
- `gate.rs` — `PowerRailGate`, `GatedSleep`, generic `GpioRailGate` (rung 1)
- `retain.rs` — validity-checked RTC retention envelope (`Retained<N>`, `RetainedCell`)
- `reset.rs` — `ResetReason`, `ResetReasonSource`, `NoopResetReasonSource`
- `rtc_clock.rs` — RTC tick arithmetic shared by both clock adapters
- `bench.rs` — bench line grammar (`bench-conformance` feature)

**`crates/rustyfarian-esp-idf-power`** — ESP-IDF (std) hardware tier for ESP32, C3, C6 and S3; cannot compile on the host (needs the ESP-IDF toolchain):
- `esp_sleep.rs` — `EspSleepManager`, `EspWakeCauseSource` (a private `SleepAttemptPort` and `WakeArmOps` over the SDK)
- `esp_adc.rs` — `EspAdcBatteryMonitor`; `esp_charging.rs` — `EspChargingMonitor` (wraps `GpioChargingMonitor`)
- `esp_gate.rs` — `HeltecV3Vext`; `esp_reset.rs`, `esp_rtc.rs` — reset reason and RTC clock; `esp_critical_section.rs` — opt-in `critical-section-impl` provider
- `lib.rs` re-exports all of `stoker`, so device firmware imports from this one crate.

**`crates/rustyfarian-esp-hal-power`** — bare-metal esp-hal tier (`no_std`, `*-none-elf` only, esp-hal `=1.2.3`, chip features C3/C6/ESP32/S3):
- `sleep.rs` — `EspHalSleepManager` (wake pins borrowed per attempt via `bind_wake_pins`, a private `SleepAttemptPort`); `wake.rs` — `EspHalWakeCauseSource`
- `adc.rs` — `EspHalAdcBatteryMonitor` (ADC1 pins only, sealed `Adc1Pin`); `charging.rs` — `EspHalChargingMonitor`
- `gate.rs`, `reset.rs`, `retain.rs`, `clock.rs` — `HeltecV3Vext`, reset reason, RTC retention cell, RTC clock
- Contract decisions for both sleep tiers live in `docs/adr/001-hal-neutral-sleep-contract.md`.

Every hardware concern is behind a trait, and every trait ships a `Noop*` mock for host tests.
Business logic lives in `stoker` at the lowest fitting rung of the ADR-004 ladder (pure fns, generic `embedded-hal` drivers, sans-IO machines) — hardware-independent and unit-tested.

## Development Workflow

Requires the Espressif `esp` Rust toolchain (installed via `espup`, then `source ~/export-esp.sh`); ESP-IDF is pinned to v6.1.
The workspace defaults to the `xtensa-esp32s3-espidf` target via `.cargo/config.toml`, so host recipes pass `--target` explicitly and scope to `-p stoker`.
Use `just` for all operations.
The main recipes are:

| Recipe | Purpose |
|:-------|:--------|
| `just check` | Check the pure `stoker` crate on the host, no ESP toolchain |
| `just test` | Host-side unit tests, no ESP toolchain |
| `just check-all` | Check everything including the ESP-IDF crate (needs espup) |
| `just check-esp32` | Check the ESP-IDF crate for the ESP32 / Feather V2 target |
| `just check-c3` | Check the ESP-IDF crate and its C3 example for ESP32-C3 |
| `just check-hal` | Check the esp-hal crate for all four chips |
| `just clippy-hal` | Clippy the esp-hal crate for all four chips |
| `just verify` | Non-modifying offline gate: fmt-check, check, clippy, test |
| `just pre-commit` | Fmt, then `verify` (modifies files, local only) |
| `just ci` | `verify` plus `cargo deny` |
| `just ci-<job>` | One recipe per CI job (`ci-fmt`, `ci-test`, `ci-c3`, `ci-hal`, …) |
| `just act [job]` | Run the CI jobs locally via `act` (needs Docker) |
| `just build-example <name>` | Build an example; chip inferred from the `idf_{chip}_{name}` prefix |
| `just run <name>` | Build, flash, and open the serial monitor |
| `just run-hal-s3 <name>` | Build and flash an esp-hal S3 example |
| `just bench <board> [check]` | Guided on-device check via rustyfarian-bench v0.5.0 (see `bench/README.md`) |

Run `just` with no arguments to list all recipes.
Building the ESP32 (Feather V2) target additionally requires the `MCU=esp32` env var (esp-idf-sys reads it).
ESP-IDF and esp-hal builds are isolated under `target/idf` and `target/hal`; an optional macOS RAM disk at `/Volumes/RustBuilds` speeds incremental builds.

## Key Conventions

**Crate boundary is the host/hardware line.** Anything host-compilable goes in `stoker`; anything touching `esp-idf-hal`/`esp-idf-sys` goes in `rustyfarian-esp-idf-power`.
Keeping logic in `stoker` is what makes `just test` work toolchain-free.

**Trait-first:** All hardware reads sit behind a trait; supporting a new board means implementing the trait, not editing logic.
Follow the `Noop*` mock pattern for any new trait.

**Board presets:** Start from `BatteryConfig::heltec_v3()` or `adafruit_feather_v2()` — each encodes a calibrated divider ratio and ADC setup.
`heltec_v3`'s `divider_ratio` (5.05) is metered on hardware, not the textbook 4.9; recalibrate against a meter with the pack connected (`bench/s3-heltec/battery-calib.toml`).

**Error handling:** `stoker` returns typed `core::error::Error` enums (`SleepError`); `rustyfarian-esp-idf-power` returns `EspError` / `EspSleepError` (`anyhow` only in examples); no `.unwrap()` outside tests.
Log via `log::info!/warn!/error!`.

**`is_sufficient` fallback:** `BatteryStatus::is_sufficient()` intentionally returns `true` for `External` and `Unknown` — never block operations when battery state is unclear.

**`EspWakeCauseSource` is a unit struct:** `EspWakeCauseSource.last_wake_cause()` is constructor + call in one expression.
Read it early in `main()`, before peripheral init.

**Docs:** one sentence per line (keeps diffs clean); use ` ```shell ` fences and keep comments out of code snippets.

## Coding Principles

- **State assumptions** before starting; if a task has multiple valid interpretations, present them rather than picking silently.
- **Simplicity first:** minimum code that solves the problem, no features beyond what was asked, no abstractions for single-use code, no error handling for impossible scenarios.
- **Surgical changes:** touch only what the task requires, so every changed line traces directly to the user's request.
- Do not improve adjacent code, comments, or formatting.
- When your changes create orphans (unused imports, variables, functions), remove them.
- Do not remove pre-existing dead code unless asked.
- **Recorded knowledge is load-bearing — verify before acting on it.** Lore, insights and comments are point-in-time facts; confirm them against the current code first.

## Important Files

- `crates/stoker/src/lib.rs` — public API, trait definitions, Noop mocks, usage examples in doc comments
- `crates/stoker/src/config.rs` — board presets and voltage conversion logic
- `docs/project-lore.md` — hardware quirks, build gotchas, SDK behaviour that caused failures; one bullet per fact; read before any non-trivial task
- `docs/hardware-setup.md` — GPIO wiring tables and power budgets for Heltec V3 and Feather V2
- `crates/rustyfarian-esp-idf-power/examples/idf_esp32_battery.rs` — complete Feather V2 example: wake-cause detection, ADC read, charging state, deep sleep
- `release-plan.md` — staged three-crate publish sequence (`stoker`, then the ESP-IDF crate, then the esp-hal crate)
