#!/usr/bin/env bash
set -euo pipefail
# release-validate.sh — pre-flight validation for the crates.io release (no actual publish)
# Usage: scripts/release-validate.sh
#   RELEASE_ALLOW_DIRTY=1 scripts/release-validate.sh   # local iteration: skip the clean-tree guard
#   RELEASE_SKIP_EXAMPLES=1 scripts/release-validate.sh # local iteration: skip the example link step
#
# Runs the full release gate: clean-tree guard, version lockstep, `just verify`,
# package-content checks, a `cargo publish --dry-run` for the host-buildable
# `stoker` crate, the `cargo deny` policy gate, an advisory `cargo audit`, and
# `just build-all-examples`, which links every example on its chip (bug 001:
# `cargo check` cannot see an SDK function that ESP-IDF declares but does not build).
# See release-plan.md for the full publication sequence.
#
# This repo's default toolchain is the `esp` channel (rust-toolchain.toml), so
# plain `cargo` already drives the Espressif Xtensa fork — no `cargo +esp` needed.
#
# CHANGELOG.md is updated (move [Unreleased] -> [X.Y.Z]) in the release commit
# BEFORE running this and tagging — it is NOT a post-publish step.
#
# Validates the three published crates (stoker + the two tiers,
# rustyfarian-esp-idf-power and rustyfarian-esp-hal-power) in dependency order;
# see release-plan.md for the full publication sequence.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CRATES=(stoker rustyfarian-esp-idf-power rustyfarian-esp-hal-power)

# Required tooling — fail fast and clearly rather than mid-step.
for tool in jq just cargo git; do
    command -v "$tool" >/dev/null 2>&1 ||
        { echo "ERROR: '$tool' is required but not found in PATH" >&2; exit 1; }
done
cargo audit --version >/dev/null 2>&1 ||
    { echo "ERROR: cargo-audit is required (cargo install cargo-audit)" >&2; exit 1; }
cargo deny --version >/dev/null 2>&1 ||
    { echo "ERROR: cargo-deny is required (cargo install cargo-deny)" >&2; exit 1; }

host_target="$("$SCRIPT_DIR/host-target.sh")"

# Per-run log files (mktemp avoids collisions across users/concurrent runs).
verify_log="$(mktemp -t release-verify.XXXXXX)"
dryrun_log="$(mktemp -t release-dryrun-stoker.XXXXXX)"
deny_log="$(mktemp -t release-deny.XXXXXX)"
audit_log="$(mktemp -t release-audit.XXXXXX)"
meta_log="$(mktemp -t release-metadata.XXXXXX)"
examples_log="$(mktemp -t release-examples.XXXXXX)"

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Release Validation — lockstep (stoker + esp-idf-power + esp-hal-power)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

echo "[1/7] Verifying clean working tree (tracked files)..."
# A release gate validates committed state. Untracked scratch dirs (review-queue/,
# tmp/) are expected and tolerated — the cargo package/publish commands below run
# with --allow-dirty solely so those untracked files don't block packaging.
# Set RELEASE_ALLOW_DIRTY=1 to skip this guard during local iteration.
if [ "${RELEASE_ALLOW_DIRTY:-0}" != "1" ]; then
    if ! git diff --quiet || ! git diff --cached --quiet; then
        echo "  ERROR: uncommitted changes to tracked files." >&2
        echo "         Commit the release prep (CHANGELOG move, metadata) first," >&2
        echo "         or re-run with RELEASE_ALLOW_DIRTY=1 for local iteration." >&2
        exit 1
    fi
    echo "  OK — no uncommitted changes to tracked files"
else
    echo "  SKIPPED — RELEASE_ALLOW_DIRTY=1 (local iteration)"
fi
echo ""

echo "[2/7] Verifying version consistency..."
# Fail loudly if metadata generation itself fails (manifest error, bad lockfile),
# rather than swallowing it and reporting a confusing "version not found".
if ! metadata=$(cargo metadata --format-version 1 2>"$meta_log"); then
    echo "  ERROR: 'cargo metadata' failed — see below" >&2
    tail -20 "$meta_log" >&2
    exit 1
fi
stoker_ver=$(echo "$metadata" | jq -r '.packages[] | select(.name == "stoker") | .version')
idf_ver=$(echo "$metadata" | jq -r '.packages[] | select(.name == "rustyfarian-esp-idf-power") | .version')
hal_ver=$(echo "$metadata" | jq -r '.packages[] | select(.name == "rustyfarian-esp-hal-power") | .version')
if [ -z "$stoker_ver" ] || [ -z "$idf_ver" ] || [ -z "$hal_ver" ]; then
    echo "  ERROR: could not resolve crate versions — is the crate split complete? (release-plan.md Phase 0)" >&2
    exit 1
fi
if [ "$stoker_ver" != "$idf_ver" ] || [ "$stoker_ver" != "$hal_ver" ]; then
    echo "  ERROR: version mismatch — stoker=$stoker_ver idf=$idf_ver hal=$hal_ver" >&2
    exit 1
fi
echo "  OK — all three crates at version $stoker_ver"
echo ""

echo "[3/7] Running 'just verify'..."
if just verify >"$verify_log" 2>&1; then
    echo "  OK — fmt-check, check, clippy, host tests"
else
    echo "  FAIL — see $verify_log" >&2
    tail -20 "$verify_log" >&2
    exit 1
fi
echo ""

echo "[4/7] Validating package contents (exact README + dual-license files)..."
for crate in "${CRATES[@]}"; do
    listing=$(cargo package --list -p "$crate" --allow-dirty 2>&1)
    missing=()
    echo "$listing" | grep -qx "LICENSE-MIT" || missing+=("LICENSE-MIT")
    echo "$listing" | grep -qx "LICENSE-APACHE" || missing+=("LICENSE-APACHE")
    echo "$listing" | grep -qx "README.md" || missing+=("README.md")
    if [ ${#missing[@]} -gt 0 ]; then
        echo "  ERROR: $crate package is missing: ${missing[*]}" >&2
        exit 1
    fi
    echo "  OK — $crate: $(echo "$listing" | wc -l | tr -d ' ') files, LICENSE-MIT + LICENSE-APACHE + README.md"
done
echo ""

echo "[5/7] cargo publish --dry-run (stoker — host-buildable, full verify)..."
if cargo publish --dry-run -p stoker --target "$host_target" --all-features --allow-dirty >"$dryrun_log" 2>&1; then
    echo "  OK — stoker packages and verify-builds"
else
    echo "  FAIL — see $dryrun_log" >&2
    tail -20 "$dryrun_log" >&2
    exit 1
fi
# rustyfarian-esp-idf-power depends on `stoker ^X.Y`. A `cargo publish --dry-run`
# for it resolves stoker against the crates.io index (the published manifest drops
# the path), which only succeeds AFTER stoker is published — so a standalone dry-run
# is not possible here. Its packaging/contents are validated above in [4/7] via
# `cargo package --list`; its real publish --dry-run happens as the ordered publish
# proceeds (publish stoker first, which unblocks it). See release-plan.md.
echo "  NOTE — rustyfarian-esp-idf-power: full publish --dry-run requires stoker on"
echo "         crates.io first; validated via package --list above and as part of the"
echo "         ordered publish (just release-dry-run-idf, then just release-publish-idf)."
echo ""

echo "[6/7] Dependency policy (cargo deny, blocking) + advisories (cargo audit, advisory)..."
if just deny >"$deny_log" 2>&1; then
    echo "  OK — cargo deny: licenses, advisories, and bans within deny.toml policy"
else
    echo "  FAIL — cargo deny policy violation; see $deny_log" >&2
    tail -20 "$deny_log" >&2
    exit 1
fi
if cargo audit >"$audit_log" 2>&1; then
    echo "  OK — cargo audit: no known vulnerabilities"
else
    echo "  NOTE — cargo audit reported findings (advisory); review $audit_log." >&2
    echo "         The blocking policy gate is cargo deny above (it honours deny.toml)." >&2
fi
echo ""

echo "[7/7] Linking every example on its chip (just build-all-examples)..."
# Skipping the bench must never also skip linking: a release links every example.
if [ "${RELEASE_SKIP_EXAMPLES:-0}" != "1" ]; then
    if just build-all-examples >"$examples_log" 2>&1; then
        echo "  OK — every example of both tiers links"
    else
        echo "  FAIL — an example does not build or link; see $examples_log" >&2
        tail -20 "$examples_log" >&2
        exit 1
    fi
else
    echo "  WARN — SKIPPED (RELEASE_SKIP_EXAMPLES=1): examples not linked; do not publish from this run" >&2
fi
echo ""

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "PRE-FLIGHT VALIDATION PASSED — ready to publish v$stoker_ver"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "Publish via the just recipes, in staged dependency order (clean tree + CARGO_REGISTRY_TOKEN):"
echo "  Stage 1: just release-publish-stoker         # wait ~2-5 min to index"
echo "  Stage 2: just release-dry-run-idf            # now resolves stoker ^X.Y from the index"
echo "  Stage 3: just release-publish-idf            # cargo publish --target xtensa-esp32s3-espidf (esp toolchain)"
echo "  Stage 4: just release-dry-run-hal            # resolves stoker ^X.Y, verify-builds on riscv32imc-unknown-none-elf"
echo "  Stage 5: just release-publish-hal            # publishes the esp-hal crate"
echo ""
echo "  rustyfarian-esp-idf-power verify-builds against its real cross-target"
echo "  (xtensa-esp32s3-espidf), NOT the host and NOT --no-verify; it needs espup."
echo "  See release-plan.md."
echo ""
echo "Then: git tag -a v$stoker_ver -m \"v$stoker_ver\" && git push --tags, and cut the GitHub release."
echo "(CHANGELOG.md was already moved [Unreleased] -> [$stoker_ver] in the release commit.)"
echo ""
echo "See release-plan.md for the full checklist and troubleshooting."
