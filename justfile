# Rustyfarian Power — development tasks
#
# The workspace defaults to the xtensa-esp32s3-espidf target via
# .cargo/config.toml, so host-side recipes pass --target explicitly to
# override it and disable the esp-idf feature.
#
# ESP-IDF builds are isolated to target/idf (vs. host/IDE builds in target/ide).
# Bare-metal (esp-hal) builds are isolated to target/hal.
# An optional macOS RAM disk at /Volumes/RustBuilds accelerates incremental builds.
#
# Run `just setup-toolchain` for first-time setup.

# rustyfarian-cli: required on macOS, where it answers the host target and the RAM-disk check below.
# It also runs flash, run, monitor, flash-hal-*, run-hal-*, ramdisk and the bench recipes (bench-list,
# bench-build, bench-flash, bench-image, bench-submit). Install the pinned release
# (ADR-006 there) with `cargo install --git https://github.com/datenkollektiv/rustyfarian-cli --tag v0.1.0 --locked`,
# or point RUSTYFARIAN_CLI at a binary.
# Other hosts (Linux CI, act) need no CLI for the check/build/CI recipes: they use scripts/host-target.sh
# and never a RAM disk.
cli := env("RUSTYFARIAN_CLI", "rustyfarian-cli")

host_target := if os() == "macos" { shell('"$1" host target', require(cli)) } else { `scripts/host-target.sh` }
# host-side recipes target only the pure `stoker` crate; the ESP-IDF crate
# cannot compile on the host (esp-idf-sys needs the Xtensa/ESP-IDF toolchain).
host_flags := "-p stoker --target " + host_target
doc_flags := "-p stoker --target " + host_target + " --no-deps"
esp32s3_target := "xtensa-esp32s3-espidf"
esp32_target := "xtensa-esp32-espidf"
c3_target := "riscv32imc-esp-espidf"
c6_target := "riscv32imac-esp-espidf"
hal_crate := "-p rustyfarian-esp-hal-power"
hal_c3_target := "riscv32imc-unknown-none-elf"
hal_c6_target := "riscv32imac-unknown-none-elf"
hal_esp32_target := "xtensa-esp32-none-elf"
hal_s3_target := "xtensa-esp32s3-none-elf"
# The esp-hal tier is no_std: `-Zbuild-std=core,alloc` on the command line overrides the
# workspace `[unstable] build-std = ["std", "panic_abort"]` in .cargo/config.toml, which
# cannot build for *-none-elf targets (fails in gimli).
hal_std := "-Zbuild-std=core,alloc"

ramdisk := "/Volumes/RustBuilds"
# `host ramdisk mounted` answers by exit code only and always checks /Volumes/RustBuilds
ramdisk_mounted := if os() == "macos" { shell('"$1" host ramdisk mounted && echo true || echo false', require(cli)) } else { "false" }
idf_dir := if ramdisk_mounted == "true" { ramdisk + "/targets/idf/" + file_name(justfile_directory()) } else { "target/idf" }
# bare-metal builds use a separate target dir so they do not thrash the IDF cache
hal_dir := if ramdisk_mounted == "true" { ramdisk + "/targets/hal/" + file_name(justfile_directory()) } else { "target/hal" }
# rustyfarian-cli build flags of every hal_* example (flash, flash-hal-*, bench-build, bench-image): release, no_std build-std
hal_cli_flags := "--release --build-std core,alloc --target-dir " + hal_dir

# Guided bench runner: a local rustyfarian-bench checkout if RUSTYFARIAN_BENCH points at one,
# otherwise the pinned release from GitHub.
# TODO: bump the pin to the first release that reads bench/bench.local.toml; v0.6.0 ignores it (no MAC pins).
bench_dir := env("RUSTYFARIAN_BENCH", "")
bench := if bench_dir != "" { 'uv run --project "' + bench_dir + '" rustyfarian-bench' } else { "uvx --from git+https://github.com/datenkollektiv/rustyfarian-bench@v0.6.0 rustyfarian-bench" }

# Remote bench settings for `bench-submit` (RUSTYFARIAN_BENCH_URL, _TOKEN, _CA_B64): SOPS-encrypted dotenv,
# git-ignored like .sops.yaml because this repository is public; exported variables win (scripts/bench-remote-env.sh).
secrets_env := justfile_directory() / "shared-secrets/secrets.env"

# act: a local rustyfarian-ci checkout if RUSTYFARIAN_CI points at one, otherwise the pushed @v1.
ci_dir := env("RUSTYFARIAN_CI", "")
ci_repo_flag := if ci_dir != "" { '--local-repository "datenkollektiv/rustyfarian-ci@v1=' + absolute_path(ci_dir) + '"' } else { "" }

# list available recipes (default)
_default:
    @just --list

# --- Build & Check --------------------------------------------------------

# check platform-independent code (no ESP toolchain required)
check:
    cargo check {{ host_flags }}

# check all code including ESP-IDF hardware implementations (requires espup)
check-all:
    CARGO_TARGET_DIR="{{ idf_dir }}" cargo check -p rustyfarian-esp-idf-power --features critical-section-impl

# check every workspace member against the default target, as the IDE does (requires espup)
check-ide:
    cargo check --workspace

# check the ESP-IDF power crate for the ESP32 target (Adafruit Feather V2, requires espup)
check-esp32:
    MCU=esp32 CARGO_TARGET_DIR="{{ idf_dir }}" cargo check -p rustyfarian-esp-idf-power --features critical-section-impl --target {{ esp32_target }}

# check the ESP-IDF power crate and its C3 examples for the ESP32-C3 target (ESP32-C3-DevKitM-1, requires espup)
check-c3:
    MCU=esp32c3 CARGO_TARGET_DIR="{{ idf_dir }}" cargo check -p rustyfarian-esp-idf-power --features critical-section-impl --target {{ c3_target }} --lib --example idf_c3_deep_sleep_gpio --example idf_c3_rtc_retention

# check the ESP-IDF power crate and its C6 examples for the ESP32-C6 target (ESP32-C6-DevKitC-1, requires espup)
check-c6:
    MCU=esp32c6 CARGO_TARGET_DIR="{{ idf_dir }}" cargo check -p rustyfarian-esp-idf-power --features critical-section-impl --target {{ c6_target }} --lib --example idf_c6_deep_sleep_gpio --example idf_c6_rtc_retention

# check the esp-hal crate for all four chips (C3, C6, ESP32, S3; esp toolchain, no espup); the first line is the stoker-only surface without `unstable`
check-hal:
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_c3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c3
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_c3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c3,unstable
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_c6_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c6,unstable
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_esp32_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32,unstable
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_s3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32s3,unstable
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_s3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32s3,unstable,examples --examples
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_esp32_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32,unstable,examples --examples
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_c6_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c6,unstable,examples --examples
    BENCH_CASE=H1 cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_c3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c3,unstable,examples,bench --examples

# check the esp-hal crate for the ESP32-C3 only (fast; esp toolchain, no espup)
check-hal-c3:
    cargo check {{ hal_std }} {{ hal_crate }} --target {{ hal_c3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c3,unstable

# build platform-independent code (no ESP toolchain required)
build:
    cargo build {{ host_flags }}

# build all code including ESP-IDF hardware implementations (requires espup)
build-all:
    CARGO_TARGET_DIR="{{ idf_dir }}" cargo build -p rustyfarian-esp-idf-power --features critical-section-impl

# --- Examples -------------------------------------------------------------

# build a named example without flashing — chip inferred from idf_{chip}_{name} prefix
build-example example:
    CARGO_TARGET_DIR="{{ idf_dir }}" scripts/build-example.sh "{{ example }}" "{{ idf_dir }}"

# build and link every example of both tiers on its chip, without flashing (release gate; slow when cold)
build-all-examples:
    #!/usr/bin/env bash
    set -euo pipefail
    # `cargo check` cannot see a declared-but-unbuilt SDK function (bug 001); only a link can
    for f in crates/rustyfarian-esp-idf-power/examples/*.rs crates/rustyfarian-esp-hal-power/examples/*.rs; do
        name="$(basename "$f" .rs)"
        echo "── $name"
        case "$name" in
            hal_c3_sleep_bench) BENCH_CASE=H1 just build-example-hal-c3 "$name" esp32c3,unstable,examples,bench ;;
            *) just bench-build "$name" ;;
        esac
    done

# build and flash a named example via rustyfarian-cli — stack and chip from the idf_{chip}_ / hal_{chip}_ prefix
flash example:
    {{ cli }} board flash "{{ example }}" {{ if example =~ '^hal_' { hal_cli_flags } else { "--target-dir " + idf_dir } }}

# build, flash, and open the interactive serial monitor — the human workflow
run example: (flash example)
    {{ cli }} board monitor --interactive

# open the interactive serial monitor on the connected device (rustyfarian-cli; Ctrl-R resets, Ctrl-C quits)
monitor:
    {{ cli }} board monitor --interactive

# build a named esp-hal example for S3 (no_std bare-metal, release optimization)
build-example-hal-s3 example:
    cargo build {{ hal_std }} {{ hal_crate }} --release --target {{ hal_s3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32s3,unstable,examples --example {{ example }}

# build and flash a named esp-hal S3 example, then open the interactive serial monitor (rustyfarian-cli)
run-hal-s3 example: (flash-hal-s3 example)
    {{ cli }} board monitor --interactive

# build and flash a named esp-hal S3 example via rustyfarian-cli, without opening the monitor (bench host scripts attach their own reader)
flash-hal-s3 example:
    {{ cli }} board flash "{{ example }}" {{ hal_cli_flags }}

# build a named esp-hal example for C3 (no_std bare-metal, release optimization, optional features)
build-example-hal-c3 example features="esp32c3,unstable,examples":
    cargo build {{ hal_std }} {{ hal_crate }} --release --target {{ hal_c3_target }} --target-dir {{ hal_dir }} --no-default-features --features {{ features }} --example {{ example }}

# build and flash a named esp-hal C3 example, then open the interactive serial monitor (rustyfarian-cli)
run-hal-c3 example features="esp32c3,unstable,examples": (flash-hal-c3 example features)
    {{ cli }} board monitor --interactive

# build and flash a named esp-hal C3 example via rustyfarian-cli, without opening the monitor (bench host scripts attach their own reader)
flash-hal-c3 example features="esp32c3,unstable,examples":
    {{ cli }} board flash "{{ example }}" "{{ features }}" {{ hal_cli_flags }}

# build a named esp-hal example for C6 (no_std bare-metal, release optimization, optional features)
build-example-hal-c6 example features="esp32c6,unstable,examples":
    cargo build {{ hal_std }} {{ hal_crate }} --release --target {{ hal_c6_target }} --target-dir {{ hal_dir }} --no-default-features --features {{ features }} --example {{ example }}

# build and flash a named esp-hal C6 example, then open the interactive serial monitor (rustyfarian-cli)
run-hal-c6 example features="esp32c6,unstable,examples": (flash-hal-c6 example features)
    {{ cli }} board monitor --interactive

# build and flash a named esp-hal C6 example via rustyfarian-cli, without opening the monitor (bench host scripts attach their own reader)
flash-hal-c6 example features="esp32c6,unstable,examples":
    {{ cli }} board flash "{{ example }}" "{{ features }}" {{ hal_cli_flags }}

# build a named esp-hal example for ESP32 (no_std bare-metal, release optimization, optional features)
build-example-hal-esp32 example features="esp32,unstable,examples":
    cargo build {{ hal_std }} {{ hal_crate }} --release --target {{ hal_esp32_target }} --target-dir {{ hal_dir }} --no-default-features --features {{ features }} --example {{ example }}

# build and flash a named esp-hal ESP32 example, then open the interactive serial monitor (rustyfarian-cli)
run-hal-esp32 example features="esp32,unstable,examples": (flash-hal-esp32 example features)
    {{ cli }} board monitor --interactive

# build and flash a named esp-hal ESP32 example via rustyfarian-cli, without opening the monitor (bench host scripts attach their own reader)
flash-hal-esp32 example features="esp32,unstable,examples":
    {{ cli }} board flash "{{ example }}" "{{ features }}" {{ hal_cli_flags }}

# erase the connected device's flash completely (use before reflashing on boot failures)
[confirm]
erase-flash:
    espflash erase-flash

# --- Bench ----------------------------------------------------------------
#
# Guided hardware checks with rustyfarian-bench (bench/bench.toml, bench/README.md), the bench.toml
# build/flash/image steps, remote runs, and the serial tools for hand-run examples.

# guided hardware check: `just bench c3-mini1 retention`, `just bench hal_c3_rtc_retention`, `just bench c3-mini1` (see bench/README.md)
bench target *args:
    {{ bench }} --repo . run "{{ target }}" {{ args }}

# list the bench scenarios (rustyfarian-cli; same output as `rustyfarian-bench list`)
bench-list:
    {{ cli }} --repo . list

# probe the connected boards (chip and MAC per port)
bench-detect:
    {{ bench }} detect

# Bench build step (bench/bench.toml): `rustyfarian-cli board build`, the same build as `flash`/`flash-hal-<chip>`; `NAME--VARIANT` sets BENCH_VARIANT
bench-build NAME:
    #!/usr/bin/env bash
    set -euo pipefail
    # rustyfarian-cli finds xtensa-esp32-elf-gcc itself (no `source ~/export-esp.sh` required)
    # `NAME--VARIANT` builds NAME with BENCH_VARIANT=VARIANT (examples that support variants read it at build time)
    name="{{ NAME }}"
    base="${name%%--*}"
    if [ "$base" != "$name" ]; then export BENCH_VARIANT="${name#*--}"; else unset BENCH_VARIANT; fi
    case "$base" in
        idf_*) {{ cli }} board build "$base" --target-dir "{{ idf_dir }}" ;;
        hal_c3_* | hal_c6_* | hal_esp32_* | hal_s3_*) {{ cli }} board build "$base" {{ hal_cli_flags }} ;;
        *) echo "bench-build: unknown name {{ NAME }} (idf_*, hal_{c3,c6,esp32,s3}_*)" >&2; exit 1 ;;
    esac

# Bench flash step (bench/bench.toml): flash a bench-build artifact to PORT, without a monitor (espflash reads ESPFLASH_PORT)
bench-flash NAME PORT:
    #!/usr/bin/env bash
    set -euo pipefail
    # rustyfarian-cli finds xtensa-esp32-elf-gcc itself (no `source ~/export-esp.sh` required)
    # `NAME--VARIANT` builds NAME with BENCH_VARIANT=VARIANT (examples that support variants read it at build time)
    name="{{ NAME }}"
    base="${name%%--*}"
    if [ "$base" != "$name" ]; then export BENCH_VARIANT="${name#*--}"; else unset BENCH_VARIANT; fi
    export ESPFLASH_PORT="{{ PORT }}"
    case "$base" in
        idf_*)       just flash "$base" ;;
        hal_c3_*)    just flash-hal-c3 "$base" ;;
        hal_c6_*)    just flash-hal-c6 "$base" ;;
        hal_esp32_*) just flash-hal-esp32 "$base" ;;
        hal_s3_*)    just flash-hal-s3 "$base" ;;
        *) echo "bench-flash: unknown name {{ NAME }} (idf_*, hal_{c3,c6,esp32,s3}_*)" >&2; exit 1 ;;
    esac

# Bench image step (bench/bench.toml, for `bench-submit`): `rustyfarian-cli board save-image`, the same build as `bench-build`, merged into OUTPUT with its bootloader and partition table
bench-image NAME OUTPUT:
    #!/usr/bin/env bash
    set -euo pipefail
    # `NAME--VARIANT` builds NAME with BENCH_VARIANT=VARIANT (examples that support variants read it at build time)
    name="{{ NAME }}"
    base="${name%%--*}"
    if [ "$base" != "$name" ]; then export BENCH_VARIANT="${name#*--}"; else unset BENCH_VARIANT; fi
    case "$base" in
        idf_*) {{ cli }} board save-image "$base" --target-dir "{{ idf_dir }}" --output "{{ OUTPUT }}" ;;
        hal_c3_* | hal_c6_* | hal_esp32_* | hal_s3_*) {{ cli }} board save-image "$base" {{ hal_cli_flags }} --output "{{ OUTPUT }}" ;;
        *) echo "bench-image: unknown name {{ NAME }} (idf_*, hal_{c3,c6,esp32,s3}_*)" >&2; exit 1 ;;
    esac

# run a check on the remote bench host (rustyfarian-cli submit --wait): `just bench-submit c3-supermini hal_c3_rtc_retention--usb`; URL, token and CA from shared-secrets/secrets.env or the environment (see bench/README.md)
bench-submit board example *args:
    scripts/bench-remote-env.sh "{{ secrets_env }}" {{ cli }} --repo . submit "{{ board }}" "{{ example }}" --wait {{ args }}

# run the C3 bench host driver (wraps `uv run scripts/c3-bench.py`)
[positional-arguments]
bench-c3 *args:
    uv run scripts/c3-bench.py "$@"

# capture a serial port for N seconds, DTR/RTS untouched, reopening after re-enumeration (wraps `uv run scripts/serial-capture.py`); e.g. just serial-capture /dev/cu.usbserial-210 30
[positional-arguments]
serial-capture port seconds baud="115200":
    uv run scripts/serial-capture.py "$@"

# stream a serial console with timestamps until Ctrl-C, with a banner when the PIR warm-up is over (default 60 s); DTR/RTS held low, reopens a dropped port; e.g. just console /dev/cu.usbserial-0001 60
[positional-arguments]
console port warmup="60" baud="115200":
    uv run scripts/serial-console.py "$@"

# --- Code Quality ---------------------------------------------------------

# run clippy on platform-independent code
clippy:
    cargo clippy {{ host_flags }} -- -D warnings

# run clippy on all code including ESP-IDF (requires espup)
clippy-all:
    CARGO_TARGET_DIR="{{ idf_dir }}" cargo clippy -p stoker -p rustyfarian-esp-idf-power --features rustyfarian-esp-idf-power/critical-section-impl -- -D warnings

# run clippy on the esp-hal crate for all four chips (C3, C6, ESP32, S3; esp toolchain, no espup)
clippy-hal:
    cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_c3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c3,unstable -- -D warnings
    cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_c6_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c6,unstable -- -D warnings
    cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_esp32_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32,unstable -- -D warnings
    cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_s3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32s3,unstable -- -D warnings
    cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_s3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32s3,unstable,examples --examples -- -D warnings
    cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_esp32_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32,unstable,examples --examples -- -D warnings
    cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_c6_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c6,unstable,examples --examples -- -D warnings
    BENCH_CASE=H1 cargo clippy {{ hal_std }} {{ hal_crate }} --target {{ hal_c3_target }} --target-dir {{ hal_dir }} --no-default-features --features esp32c3,unstable,examples,bench --examples -- -D warnings

# run host-side unit tests (no ESP toolchain required)
test:
    cargo test {{ host_flags }}

# run host-side tests with the off-by-default `bench-conformance` feature (shared bench grammar doctest)
test-bench:
    cargo test {{ host_flags }} --features bench-conformance

# run host-side tests with stdout/stderr visible
test-verbose:
    cargo test {{ host_flags }} -- --nocapture

# run a single named test
test-one name:
    cargo test {{ host_flags }} {{ name }}

# format all code
fmt:
    cargo fmt

# check formatting without modifying files
fmt-check:
    cargo fmt -- --check

# --- Documentation --------------------------------------------------------

# build rustdoc for platform-independent code
doc:
    cargo doc {{ doc_flags }}

# build and open docs in browser
doc-open:
    cargo doc {{ doc_flags }} --open

# --- Build Environment ----------------------------------------------------

# report development tooling status (Rust, esp toolchain, espflash, ESP-IDF, RAM disk)
doctor:
    @scripts/doctor.sh "{{ ramdisk }}" "{{ idf_dir }}" "{{ cli }}"

# manage the shared RAM disk via rustyfarian-cli: just ramdisk attach | detach | prune [DAYS]
ramdisk action *args:
    @{{ cli }} host ramdisk {{ action }} {{ args }}

# edit the SOPS-encrypted remote bench settings (shared-secrets/secrets.env) in $EDITOR; creates the file on first use
secrets-edit:
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p "$(dirname "{{ secrets_env }}")"
    rc=0
    sops "{{ secrets_env }}" || rc=$?
    # 200 is sops' "file has not been modified", not an error
    if [ "$rc" -eq 200 ]; then
        exit 0
    fi
    exit "$rc"

# ensure the IDF-built bootloader is cached for the given chip
ensure-bootloader chip:
    CARGO_TARGET_DIR="{{ idf_dir }}" scripts/ensure-bootloader.sh "{{ chip }}" "{{ idf_dir }}"

# --- Maintenance ----------------------------------------------------------

# check dependency licenses, advisories, and bans
deny:
    cargo deny check

# audit dependencies for known security advisories (RUSTSEC)
audit:
    [ -f Cargo.lock ] || cargo generate-lockfile
    cargo audit

# update dependencies
update:
    cargo update

# clean only the bare-metal (esp-hal) target dir; keeps the ESP-IDF cache
clean-hal:
    cargo clean --target-dir {{ hal_dir }}

# clean build artifacts: the whole local target/ (also builds from before the RAM disk was mounted), then the RAM disk dirs if mounted
clean:
    cargo clean --target-dir target
    cargo clean --target-dir {{ idf_dir }}
    cargo clean --target-dir {{ hal_dir }}

# --- CI host jobs ---------------------------------------------------------
#
# Called by the shared rustyfarian-ci host-checks.yml (`just ci-<check>`) from
# fmt.yml, clippy.yml, audit.yml and rust.yml.

# CI: format check
ci-fmt: fmt-check

# CI: lint the pure crate
ci-clippy: clippy

# CI: type-check and test the pure crate, including the shared bench grammar (`bench-conformance`)
ci-test: check test test-bench

# CI: cargo-deny licenses, advisories, bans and sources
ci-deny: deny

# CI: cargo-audit advisories
ci-audit: audit

# Set RUSTYFARIAN_CI to a local rustyfarian-ci checkout to test unpushed reusable workflows.
# The default runs the host jobs; run a chip job with e.g. `just act c3` or `just act hal`.
[doc('run the CI jobs locally via act: all host jobs, or one (`just act fmt`; requires Docker + act)')]
act job="":
    #!/usr/bin/env bash
    set -euo pipefail
    for j in {{ if job == "" { "fmt clippy test deny audit" } else { job } }}; do
        act -j "$j" --pull=false -P ubuntu-latest=catthehacker/ubuntu:act-latest {{ ci_repo_flag }}
    done

# --- CI chip jobs ---------------------------------------------------------
#
# One aggregate recipe per CI job (.github/workflows/rust.yml, cross-target-esp-hal.yml), so CI and a
# local run execute the same steps. Provider failures are link-time facts (ADR-003
# point 5), so these link the representative firmware per tier and chip, which
# `cargo check` cannot do; every chip and tier links at least one example.

# CI: ESP-IDF tier on the C3: check, then link both C3 examples (requires espup)
ci-c3: check-c3 (build-example "idf_c3_deep_sleep_gpio") (build-example "idf_c3_rtc_retention")

# CI: ESP-IDF tier on the C6: check, then link both C6 examples (requires espup)
ci-c6: check-c6 (build-example "idf_c6_deep_sleep_gpio") (build-example "idf_c6_rtc_retention")

# CI: ESP-IDF tier on the S3: link all three S3 examples (requires espup)
ci-s3: (build-example "idf_s3_rtc_retention") (build-example "idf_s3_deep_sleep_gpio") (build-example "idf_s3_power_rail_gate")

# CI: ESP-IDF tier on the original ESP32: check, then link the deep-sleep and battery examples (requires espup)
ci-esp32: check-esp32 (build-example "idf_esp32_deep_sleep_gpio") (build-example "idf_esp32_battery")

# CI: esp-hal tier: check all four chips, then link the C3, C6, ESP32 and S3 examples plus one bench case (esp toolchain, no espup)
ci-hal: check-hal (build-example-hal-c3 "hal_c3_deep_sleep_gpio") (build-example-hal-c3 "hal_c3_rtc_retention") (build-example-hal-s3 "hal_s3_deep_sleep_gpio") (build-example-hal-s3 "hal_s3_power_rail_gate") (build-example-hal-s3 "hal_s3_battery") (build-example-hal-esp32 "hal_esp32_battery") (build-example-hal-esp32 "hal_esp32_deep_sleep_gpio") (build-example-hal-c6 "hal_c6_deep_sleep_gpio")
    BENCH_CASE=H1 just build-example-hal-c3 hal_c3_sleep_bench esp32c3,unstable,examples,bench

# --- Composite ------------------------------------------------------------

# full pre-commit verification: format, then verify (modifies files — local use only)
pre-commit: fmt verify

# non-modifying, offline host verification (format check, check, lint, test): fails on any anomaly
verify: fmt-check
    cargo check {{ host_flags }}
    cargo clippy {{ host_flags }} -- -D warnings
    cargo clippy {{ host_flags }} --features bench-conformance -- -D warnings
    cargo test {{ host_flags }}
    cargo test {{ host_flags }} --features bench-conformance

# CI-equivalent verification (non-modifying): verify, then deny
ci: verify deny

# --- Release --------------------------------------------------------------
#
# Three crates publish in dependency order: stoker (pure, host-buildable) first,
# then the two tiers, rustyfarian-esp-idf-power and rustyfarian-esp-hal-power,
# which resolve stoker ^X.Y from crates.io once it is live. The default
# toolchain is the esp channel, so plain `cargo` drives the Xtensa fork — no
# `cargo +esp` needed.
# See release-plan.md for the full staged sequence, credentials, and rollback.

# show the staged release flow at a glance (full detail in release-plan.md)
release-help:
    @echo "Staged release flow (see release-plan.md for detail):"
    @echo "  1. just release-publish-validate   # preflight gate (no upload)"
    @echo "  2. just release-publish-stoker     # Stage 1: publish pure crate, then wait ~2-5 min to index"
    @echo "  3. just release-dry-run-idf        # Stage 2: resolves stoker ^X.Y from crates.io"
    @echo "  4. just release-publish-idf        # Stage 3: publish ESP-IDF crate (xtensa-esp32s3-espidf)"
    @echo "  5. just release-dry-run-hal        # Stage 4: esp-hal crate (riscv32imc-unknown-none-elf, -Zbuild-std=core,alloc)"
    @echo "  6. just release-publish-hal        # Stage 5: publish esp-hal crate"
    @echo "  7. git tag -a v<version> && git push --tags, then cut the GitHub release"

# pre-flight release validation (clean-tree guard, version lockstep, verify, package contents, stoker dry-run, deny, audit, example links) — see release-plan.md
release-publish-validate:
    scripts/release-validate.sh

# dry-run package stoker against the host target (pure crate; no upload)
release-dry-run-stoker:
    cargo publish --dry-run -p stoker --target {{ host_target }} --all-features

# NOTE: only succeeds AFTER stoker is published to crates.io (resolves stoker ^X.Y from the index)
[doc('dry-run package rustyfarian-esp-idf-power against the ESP32-S3 target (no upload; requires espup)')]
release-dry-run-idf:
    CARGO_TARGET_DIR="{{ idf_dir }}" cargo publish --dry-run -p rustyfarian-esp-idf-power --target {{ esp32s3_target }}

# NOTE: only succeeds AFTER stoker is published to crates.io (resolves stoker ^X.Y from the index)
[doc('dry-run package rustyfarian-esp-hal-power against the ESP32-C3 target (no upload; esp toolchain, no espup)')]
release-dry-run-hal:
    cargo publish --dry-run {{ hal_std }} -p rustyfarian-esp-hal-power --target {{ hal_c3_target }} --target-dir {{ hal_dir }}

# Stage 1 — publish stoker (pure) to crates.io
[confirm]
release-publish-stoker:
    cargo publish -p stoker --target {{ host_target }} --all-features

# Stage 3 — publish rustyfarian-esp-idf-power to crates.io (requires espup; run after stoker is indexed)
[confirm]
release-publish-idf:
    CARGO_TARGET_DIR="{{ idf_dir }}" cargo publish -p rustyfarian-esp-idf-power --target {{ esp32s3_target }}

# Stage 4 — publish rustyfarian-esp-hal-power to crates.io (esp toolchain; run after stoker is indexed)
[confirm]
release-publish-hal:
    cargo publish {{ hal_std }} -p rustyfarian-esp-hal-power --target {{ hal_c3_target }} --target-dir {{ hal_dir }}

# --- Setup ----------------------------------------------------------------

# install the ESP-IDF toolchain via espup
setup-toolchain:
    espup install
