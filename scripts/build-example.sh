#!/usr/bin/env bash
set -euo pipefail
# build-example.sh — build an idf_{chip}_{name} example without flashing
# Usage: scripts/build-example.sh <example> [idf_dir]
#   example: idf_{chip}_{name}  e.g. idf_esp32_battery, idf_s3_battery, idf_c3_deep_sleep_gpio, idf_c6_deep_sleep_gpio, idf_s3_deep_sleep_gpio
#   idf_dir: target directory for ESP-IDF builds (default: target/idf)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ $# -lt 1 ]; then
    printf 'Usage: %s <example> [idf_dir]\n  example: idf_{chip}_{name}  e.g. idf_esp32_battery\n' "$0" >&2
    exit 2
fi

example="$1"
idf_dir="${2:-target/idf}"
prefix=$(printf '%s' "$example" | cut -d_ -f1)
chip=$(printf '%s' "$example" | cut -d_ -f2)

case "$prefix" in
    idf) ;;
    *) printf 'Unknown driver prefix "%s" in example "%s". Supported: idf\n' "$prefix" "$example" >&2; exit 1 ;;
esac

case "$chip" in
    esp32)   target="xtensa-esp32-espidf"   ; mcu="esp32"   ;;
    esp32s3) target="xtensa-esp32s3-espidf" ; mcu="esp32s3" ;;
    s3)      target="xtensa-esp32s3-espidf" ; mcu="esp32s3" ;;
    c3)      target="riscv32imc-esp-espidf" ; mcu="esp32c3" ;;
    c6)      target="riscv32imac-esp-espidf" ; mcu="esp32c6" ;;
    *) printf 'Unknown chip "%s" in example "%s". Supported: esp32, esp32s3, s3, c3, c6\n' "$chip" "$example" >&2; exit 1 ;;
esac

# Set up the Xtensa GCC toolchain if not already in PATH (RISC-V chips do not need it).
if [ "$chip" != "c3" ] && [ "$chip" != "c6" ]; then
    # shellcheck source=./xtensa-toolchain.sh
    . "$SCRIPT_DIR/xtensa-toolchain.sh"
    setup_xtensa_toolchain
fi

# Enable only the features the example declares in `[[example]] required-features`, so every
# other example links with the crate defaults (no critical-section provider) as firmware would.
features=$(awk -v ex="$example" '
    /^\[\[example\]\]/ { in_example = 1; name = ""; next }
    /^\[/ { in_example = 0 }
    in_example && /^name *=/ { name = $0; gsub(/^name *= *"|".*$/, "", name) }
    in_example && /^required-features *=/ && name == ex { gsub(/^required-features *= *\[|\].*$|"| /, ""); print }
' "$SCRIPT_DIR/../crates/rustyfarian-esp-idf-power/Cargo.toml")

printf 'Building %s for %s%s...\n' "$example" "$target" "${features:+ with features $features}"
export CARGO_TARGET_DIR="$idf_dir"
# rustyfarian-cli sets ESP_IDF_SYS_ROOT_CRATE, which esp-idf-sys tracks; setting the same value here
# keeps script and CLI builds sharing one up-to-date esp-idf-sys build instead of rerunning it on every switch.
export ESP_IDF_SYS_ROOT_CRATE="rustyfarian-esp-idf-power"
MCU="$mcu" cargo build --release \
    ${features:+--features "$features"} \
    --target "$target" \
    --example "$example" \
    -p rustyfarian-esp-idf-power
