# Bench

Guided, rerunnable hardware checks for both power tiers ([ADR-005](../docs/adr/005-adopt-rustyfarian-bench.md)).
The runner is [`rustyfarian-bench`](https://github.com/datenkollektiv/rustyfarian-bench) (Python + uv).
It needs `uv`, `espflash`, the ESP-RS toolchain (`espup`) and `rustyfarian-cli` (`cargo install --git https://github.com/datenkollektiv/rustyfarian-cli --tag v0.1.0 --locked`), which runs `bench-list`, `bench-build` and `bench-flash` and finds the Xtensa linker itself, so no `source ~/export-esp.sh` is needed.
The per-board READMEs are the record of what is tested on hardware: one row per scenario, with what a pass proves.

| Board                                  | Directory                        | Last full pass |
|:---------------------------------------|:---------------------------------|:---------------|
| ESP32-C3-DevKitM-1 (ESP32-C3-MINI-1)   | [c3-mini1/](c3-mini1/)           | 2026-11-08     |
| ESP32-C3 SuperMini (remote bench)      | [c3-supermini/](c3-supermini/)   | 2026-12-04 (remote, unattended; wave 2026-12 stack) |
| Heltec WiFi LoRa 32 V3 (S3)            | [s3-heltec/](s3-heltec/)         | 2026-11-10     |
| Adafruit ESP32 Feather V2              | [esp32-feather/](esp32-feather/) | 2026-11-10     |
| CrowPanel 1.28" HMI (S3)               | [s3/](s3/)                       | 2026-11-10     |
| ESP32-C6-DevKitC-1                     | `c6/`                            | open           |

A full pass is every scenario of the board in both modes, on both tiers where a twin exists.
The passes dated before 2026-12-04 ran on esp-idf-hal 0.47 and esp-hal 1.2.2; on the wave 2026-12 stack those boards are compile- and link-verified only.

## Running a check

From this repo's root; `just bench` and `just bench-detect` run `rustyfarian-bench` v0.9.0 from GitHub, or from a local checkout if `RUSTYFARIAN_BENCH` points at one, while `just bench-list` runs `rustyfarian-cli` (same output):

```shell
just bench c3-mini1 retention
just bench hal_c3_rtc_retention
just bench s3-heltec rail-gate --no-build
just bench c3-mini1
just bench-list
just bench-detect
```

To run unreleased runner changes from the sibling checkout:

```shell
RUSTYFARIAN_BENCH=../rustyfarian-bench just bench c3-mini1 pir-wake
```

A board's checks split into steps the log can judge and steps that need a person (a `confirm`, or `attended = true` such as the PIR wave).
Run the long, hands-off part first and walk away, then the short attended part:

```shell
just bench c3-mini1 --unattended
just bench c3-mini1 --attended
```

Each result records its `mode`, so a pass in one mode is not a full pass; a release needs both.

The runner builds first, waits for the board (plug it in when asked), flashes, resets, and guides each step with an automatic verdict.
A scenario runs the hal example first, then offers its idf twin.
The Heltec V3 and the CrowPanel are both ESP32-S3; a git-ignored `bench.local.toml` pins each by its MAC, so both can stay attached without `--port`.
The run then says "pinned by bench.local.toml".
Detection probes every candidate port with espflash, which resets whatever is on it, so pin `--port` while the PPK2 or another board is attached.

## Per-machine board pins

MACs differ on every machine, so they stay out of git (family check B08).
Copy the template, then add a `mac` key under each board with the MAC `just bench-detect` shows for it:

```shell
cp bench/bench.local.toml.example bench/bench.local.toml
just bench-detect
```

The file may set only `mac`, `usb_id`, `usb_serial` and `baud` on boards that `bench.toml` defines; anything else is a load error.
A `mac` must have the form `aa:bb:cc:dd:ee:ff`.
`submit` never sends its values: remote jobs see only `bench.toml`.
The pinned runner (v0.9.0) reads the file; runner releases up to v0.6.0 ignore it.

## Remote bench

`just bench-submit BOARD EXAMPLE` builds here, writes the merged image (`just bench-image`), uploads it with the scenario to a bench host's `rustyfarian-bench serve`, waits, and exits with the verdict (rustyfarian-cli `submit --wait`).
```shell
just bench-submit c3-supermini hal_c3_rtc_retention--usb
just bench-submit c3-supermini idf_c3_rtc_retention--usb
```

The remote host's ESP32-C3 is a SuperMini with a USB-Serial-JTAG console, so its checks are the [c3-supermini/](c3-supermini/) ones; the `c3-mini1` checks expect a UART bridge and lose the line after each wake there.

The settings come from the environment first, otherwise from `shared-secrets/secrets.env`, a SOPS-encrypted dotenv decrypted in memory only (`scripts/bench-remote-env.sh`, as in rustyfarian-network):

| Key                        | Required | Meaning                                              |
|:---------------------------|:---------|:-----------------------------------------------------|
| `RUSTYFARIAN_BENCH_URL`    | yes      | Bench host, e.g. `https://bench.example.net:8443`    |
| `RUSTYFARIAN_BENCH_TOKEN`  | yes      | Bearer token                                         |
| `RUSTYFARIAN_BENCH_CA_B64` | no       | Base64 of the bench's private CA certificate (PEM)   |

- An exported `RUSTYFARIAN_BENCH_CA` (a PEM file path) wins over `RUSTYFARIAN_BENCH_CA_B64`.
- The secrets file is decrypted only when the URL or the token is missing; with both exported, also export the CA if the bench needs one.
- `shared-secrets/` and `.sops.yaml` are git-ignored, because this repository is public; each contributor sets them up once (age key via `SOPS_AGE_KEY_FILE`, a `.sops.yaml` rule for `shared-secrets/*.env`), then runs `just secrets-edit`.
- `--check NAME`, `--no-build` and `--image PATH` pass through.
- `https://` trusts only the certificate in `RUSTYFARIAN_BENCH_CA`; a token goes over plain `http://` only to loopback.
- Exit codes: 0 pass, 3 unverified or incomplete, 1 build failure or another verdict, 2 config error, refused scenario or unreachable host, 130 Ctrl-C (the job keeps running).
- The remote run is unattended: only the steps without a `confirm` or `attended = true` run, so its verdict is never a full pass.
- `esp32-feather/ext1-wake`, `s3/touch-wake` and `s3-heltec/rail-gate-ve` have no unattended step and are refused before the build.
- The host picks a board by chip only (`bench.local.toml` is never sent), so it must not have the Heltec V3 and the CrowPanel attached together.

## Layout

- `bench.toml` — build/flash/image commands and the boards (chip, no MAC).
- `bench.local.toml` — per-machine board MACs (git-ignored); `bench.local.toml.example` is its template.
- `<board>/<check>.toml` — one scenario: the examples it runs and the shared steps.
- `<board>/logs/` — captured serial output per run (git-ignored).
- `<board>/results.jsonl` — one JSON line per example run (git-ignored: it records board MACs).

The commands call `just bench-build NAME`, `just bench-flash NAME PORT` and `just bench-image NAME OUTPUT`.
They dispatch on the name: `idf_*` through rustyfarian-cli with the IDF target dir, `hal_<chip>_*` as a release `-Zbuild-std` build; `bench-flash` goes through `flash` / `flash-hal-<chip>`.
Scenarios use the default build of each example, or a **bench variant**.
`NAME--VARIANT` in a scenario's `examples` makes `bench-build`, `bench-flash` and `bench-image` build NAME with `BENCH_VARIANT=VARIANT`.
Examples that support variants read it at build time and fail the build on an unknown value; results and logs keep the full `NAME--VARIANT`.
The older per-example switches (`C3_SLEEP_TIMER_MS`, `C3_RET_ACTION`, …) do not reach the runner until an example maps them to a variant.

## Relation to the other bench tools

- `just bench-c3` (`scripts/c3-bench.py`) drives the two-board C3 sleep cases with the WROOM stimulus.
- The `just bench-c3` operating guide is [c3-devkitm1-sleep-bench-plan-v1](../docs/bench/c3-devkitm1-sleep-bench-plan-v1.md).
- `just serial-capture PORT SECONDS` records a timestamped serial log without touching DTR/RTS, for a hand-run example that no scenario covers.
- This bench covers the default builds and the bench variants: one guided check per facet, rerunnable and comparable across tiers.

## Recording a result

- Record any non-obvious gotcha in `docs/project-lore.md`.
