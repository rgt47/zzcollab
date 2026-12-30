#!/bin/bash
##############################################################################
# ZZCOLLAB CAPTURE TEST MATRIX
##############################################################################
#
# Phase 4 of the reproducibility-toggle plan (Section 7). Scaffolds throwaway
# compendia across the capture combinations and asserts the generator's output:
# the reported level, the presence-driven artifacts, the .zzcollab-state record,
# and zzc verify coherence. These are the rows that need no Docker build, so the
# suite runs in ordinary CI; the build rows live in test-scaffold-build-run.sh.
#
#   backend (renv) | environment (Docker) | level | how reached
#   ---------------+----------------------+-------+--------------------------
#   off            | off                  | L0    | init only
#   on             | off                  | L1    | init + zzc renv
#   off            | on                   | L2    | init + zzc docker --no-renv
#   on             | on                   | L2    | init + zzc docker
#
# Run individually:
#   bash tests/shell/test-capture-matrix.sh
##############################################################################

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test_helpers.sh"

ZZCOLLAB_SH="$ZZCOLLAB_ROOT/zzcollab.sh"

##############################################################################
# Fixtures: a seeded user config makes init non-interactive (the identity gate
# blocks init otherwise), and a scaffold helper drives init into a fresh dir.
##############################################################################

# Seed a minimal user config under the temp dir and point zzcollab at it.
# Must be called after setup_test (which cd's into TEST_TEMP_DIR).
_seed_config() {
    mkdir -p cfg proj
    cat > cfg/config.yaml << 'EOF'
author:
  name: "Matrix Tester"
  email: "matrix@example.com"
  affiliation: "Test Institute"
defaults:
  profile_name: "analysis"
  r_version: "4.6.0"
license:
  type: "GPL-3"
EOF
    export ZZCOLLAB_CONFIG_USER="$PWD/cfg/config.yaml"
    export ZZCOLLAB_CONFIG_USER_DIR="$PWD/cfg"
}

# Run a zzcollab command in the project dir, non-interactively, quietly.
# (R version comes from the seeded config; the combinable-command dispatcher
# does not accept a trailing --r-version after the renv route.)
_zzc() {
    ZZCOLLAB_ACCEPT_DEFAULTS=true ZZCOLLAB_NO_BUILD=true \
        bash "$ZZCOLLAB_SH" "$@" < /dev/null > /dev/null 2>&1
}

# Remove renv with the confirmation supplied. ACCEPT_DEFAULTS is deliberately
# NOT set here: under accept-defaults zzc_read ignores piped input and defaults
# the [y/N] confirm to No, cancelling the removal.
_zzc_rm_renv() {
    printf 'y\n' | ZZCOLLAB_NO_BUILD=true bash "$ZZCOLLAB_SH" rm renv > /dev/null 2>&1
}

# Echo the level token (L0/L1/L2/L3) zzc status reports for the current dir.
_status_level() {
    ZZCOLLAB_ACCEPT_DEFAULTS=true bash "$ZZCOLLAB_SH" status . < /dev/null 2>&1 \
        | sed -n 's/.*level: \(L[0-9]\).*/\1/p' | head -1
}

# Run zzc verify (coherence tier) and echo its exit code.
_verify_rc() {
    ZZCOLLAB_ACCEPT_DEFAULTS=true bash "$ZZCOLLAB_SH" verify . < /dev/null > /dev/null 2>&1
    echo $?
}

# Read a key from .zzcollab-state in the current dir (local to this test, so the
# harness need not source status.sh).
_state_get() {
    [[ -f .zzcollab-state ]] || return 0
    grep -m1 "^${1}=" .zzcollab-state 2>/dev/null | cut -d= -f2- || true
}

##############################################################################
# Cell: off / off -> L0 (init only, no renv, no Docker)
##############################################################################

test_matrix_L0_locatable() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init exited non-zero"; teardown_test; return 1; }

    assert_file_exists "DESCRIPTION"     "L0: DESCRIPTION must exist"
    assert_file_exists ".zzcollab-state" "L0: state record must exist"
    assert_false "[[ -f renv.lock ]]"    "L0: no renv.lock expected"
    assert_false "[[ -f Dockerfile ]]"   "L0: no Dockerfile expected"
    assert_equals "L0" "$(_status_level)" "L0: status level"
    assert_equals "0"  "$(_verify_rc)"    "L0: verify coherence must pass"

    teardown_test
}

##############################################################################
# Cell: on / off -> L1 (init + zzc renv, no Docker)
##############################################################################

test_matrix_L1_pinned_packages() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init exited non-zero"; teardown_test; return 1; }
    _zzc renv || { echo "FAIL: zzc renv exited non-zero"; teardown_test; return 1; }

    assert_file_exists "renv.lock"      "L1: renv.lock must exist"
    assert_false "[[ -f Dockerfile ]]"  "L1: no Dockerfile expected"
    assert_equals "L1" "$(_status_level)" "L1: status level"
    assert_equals "0"  "$(_verify_rc)"    "L1: verify coherence must pass"

    teardown_test
}

##############################################################################
# Cell: off / on -> L2 (init + zzc docker --no-renv; DESCRIPTION-install)
##############################################################################

test_matrix_L2_description_backend() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init exited non-zero"; teardown_test; return 1; }
    _zzc docker --no-renv --profile analysis || { echo "FAIL: zzc docker --no-renv exited non-zero"; teardown_test; return 1; }

    assert_file_exists "Dockerfile"     "L2-desc: Dockerfile must exist"
    assert_false "[[ -f renv.lock ]]"   "L2-desc: no renv.lock expected"
    assert_equals "description" "$(_state_get install_mode)" "L2-desc: install_mode"
    assert_true "grep -q '^COPY DESCRIPTION' Dockerfile" "L2-desc: Dockerfile copies DESCRIPTION"
    assert_equals "L2" "$(_status_level)" "L2-desc: status level"
    assert_equals "0"  "$(_verify_rc)"    "L2-desc: verify coherence must pass"

    teardown_test
}

##############################################################################
# Cell: on / on -> L2 (init + zzc docker; renv-restore)
##############################################################################

test_matrix_L2_renv_backend() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init exited non-zero"; teardown_test; return 1; }
    _zzc docker --profile analysis || { echo "FAIL: zzc docker exited non-zero"; teardown_test; return 1; }

    assert_file_exists "Dockerfile"  "L2-renv: Dockerfile must exist"
    assert_file_exists "renv.lock"   "L2-renv: renv.lock must exist"
    assert_equals "renv" "$(_state_get install_mode)" "L2-renv: install_mode"
    assert_true "grep -q '^COPY renv.lock' Dockerfile" "L2-renv: Dockerfile copies renv.lock"
    assert_equals "L2" "$(_status_level)" "L2-renv: status level"
    assert_equals "0"  "$(_verify_rc)"    "L2-renv: verify coherence must pass"

    teardown_test
}

##############################################################################
# Toggle round-trip: L2-renv -> rm renv (L2-desc) -> renv (L2-renv).
# Asserts the generator self-adapts coherently in both directions.
##############################################################################

test_matrix_renv_toggle_roundtrip() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init exited non-zero"; teardown_test; return 1; }
    _zzc docker --profile analysis || { echo "FAIL: docker exited non-zero"; teardown_test; return 1; }
    assert_equals "renv" "$(_state_get install_mode)" "roundtrip: starts renv"

    _zzc_rm_renv
    assert_false "[[ -f renv.lock ]]" "roundtrip: renv.lock gone after rm renv"
    assert_equals "description" "$(_state_get install_mode)" "roundtrip: now description"
    assert_true "grep -q '^COPY DESCRIPTION' Dockerfile" "roundtrip: Dockerfile flipped to DESCRIPTION"
    assert_equals "0" "$(_verify_rc)" "roundtrip: verify passes in description mode"

    _zzc renv || { echo "FAIL: zzc renv exited non-zero"; teardown_test; return 1; }
    assert_file_exists "renv.lock" "roundtrip: renv.lock back after zzc renv"
    assert_equals "renv" "$(_state_get install_mode)" "roundtrip: back to renv"
    assert_true "grep -q '^COPY renv.lock' Dockerfile" "roundtrip: Dockerfile flipped back to renv"
    assert_equals "0" "$(_verify_rc)" "roundtrip: verify passes back in renv mode"

    teardown_test
}

##############################################################################
# Negative control: a deliberately broken state must fail verify.
##############################################################################

test_matrix_verify_detects_drift() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init exited non-zero"; teardown_test; return 1; }
    _zzc docker --profile analysis || { echo "FAIL: docker exited non-zero"; teardown_test; return 1; }

    # Remove renv.lock while leaving install_mode=renv and COPY renv.lock: the
    # exact dangling state a broken toggle would produce.
    rm -f renv.lock
    assert_equals "1" "$(_verify_rc)" "drift: verify must fail on missing renv.lock"

    teardown_test
}

##############################################################################
# Phase 5 migration: doctor is toggle-aware and back-fills the state record.
##############################################################################

# Run doctor on the current dir; echo its exit code.
_doctor_rc() {
    bash "$ZZCOLLAB_ROOT/modules/doctor.sh" "$@" < /dev/null > /dev/null 2>&1
    echo $?
}

# An L1 repo (renv, no Docker) is a valid lower capture level, not a broken
# workspace: doctor must not flag the absent Dockerfile.
test_migration_doctor_toggle_aware() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    _zzc renv          || { echo "FAIL: renv"; teardown_test; return 1; }

    assert_false "[[ -f Dockerfile ]]" "toggle-aware: L1 has no Dockerfile"
    assert_equals "0" "$(_doctor_rc .)" "toggle-aware: doctor must pass on L1 (no Dockerfile)"

    teardown_test
}

# A repo created before .zzcollab-state existed is back-filled from artifact
# presence by 'doctor --fix', without deleting any primary artifact.
test_migration_doctor_backfills_state() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force              || { echo "FAIL: init"; teardown_test; return 1; }
    _zzc docker --profile analysis || { echo "FAIL: docker"; teardown_test; return 1; }

    # Simulate a pre-state (legacy) repo.
    rm -f .zzcollab-state
    assert_equals "1" "$(_doctor_rc .)" "backfill: missing state is flagged without --fix"

    # Back-fill and confirm the record is reconstructed from presence.
    _doctor_rc . --fix > /dev/null
    assert_file_exists ".zzcollab-state" "backfill: state record written"
    assert_equals "renv" "$(_state_get install_mode)" "backfill: install_mode from COPY renv.lock"
    assert_true "grep -q '^base_image=rocker' .zzcollab-state" "backfill: base from Dockerfile FROM"
    assert_true "grep -q '^r_version=' .zzcollab-state"        "backfill: r_version recovered"
    assert_equals "0" "$(_doctor_rc .)" "backfill: doctor clean after back-fill"

    teardown_test
}

##############################################################################
# Outdated-template advisory must respect version *direction*: a stamp newer
# than the current template (e.g. a project predating a version reset) is not
# outdated and must not be nudged toward a downgrade. Only a strictly older
# stamp is flagged. Regression guard for the naive string-inequality check.
##############################################################################

test_outdated_banner_respects_version_direction() {
    setup_test
    _seed_config
    cd proj

    local out
    # Stamps far newer than any current template version: not outdated.
    printf '# zzcollab Makefile v999.0.0\n'   > Makefile
    printf '# zzcollab .Rprofile v999.0.0\n'  > .Rprofile
    printf '# zzcollab Dockerfile v999.0.0\n' > Dockerfile
    out=$(ZZCOLLAB_ACCEPT_DEFAULTS=true bash "$ZZCOLLAB_SH" status . < /dev/null 2>&1)
    if echo "$out" | grep -q "Outdated templates"; then
        echo "FAIL: newer-than-template stamps flagged as outdated"
        teardown_test; return 1
    fi

    # Stamps older than the current template: still flagged.
    printf '# zzcollab Makefile v0.0.1\n'   > Makefile
    printf '# zzcollab .Rprofile v0.0.1\n'  > .Rprofile
    printf '# zzcollab Dockerfile v0.0.1\n' > Dockerfile
    out=$(ZZCOLLAB_ACCEPT_DEFAULTS=true bash "$ZZCOLLAB_SH" status . < /dev/null 2>&1)
    if ! echo "$out" | grep -q "Outdated templates"; then
        echo "FAIL: older-than-template stamps not flagged as outdated"
        teardown_test; return 1
    fi
    # The fix is 'zzc update'; 'zzc doctor --fix' bumps only the stamp line.
    if ! echo "$out" | grep "Outdated templates" | grep -q "Run: zzc update"; then
        echo "FAIL: outdated banner does not point to 'zzc update'"
        teardown_test; return 1
    fi

    teardown_test
}

##############################################################################
# Data-integrity toggle: zzc data writes a manifest, verify checks it, rm
# removes it. A capture feature with a presence-driven artifact.
##############################################################################

test_toggle_data_integrity() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    echo "immutable source row" > analysis/data/raw_data/sample.csv
    _zzc data || { echo "FAIL: zzc data"; teardown_test; return 1; }

    assert_file_exists "data-manifest.sha256" "data: manifest written"
    assert_equals "0" "$(_verify_rc .)" "data: verify passes when data matches manifest"

    # Tampering with the immutable data must make verify fail.
    echo "tampered row" >> analysis/data/raw_data/sample.csv
    assert_equals "1" "$(_verify_rc .)" "data: verify fails when data changed"

    # Refreshing the manifest re-establishes the match.
    _zzc data || { echo "FAIL: zzc data refresh"; teardown_test; return 1; }
    assert_equals "0" "$(_verify_rc .)" "data: verify passes again after refresh"

    _zzc rm data
    assert_false "[[ -f data-manifest.sha256 ]]" "data: manifest removed by rm data"

    teardown_test
}

##############################################################################
# Code-quality toggle: a validation feature (does not move the level). Its
# artifact is .pre-commit-config.yaml; zzc status reports it on/off.
##############################################################################

test_toggle_code_quality() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    assert_false "[[ -f .pre-commit-config.yaml ]]" "code-quality: off by default"

    _zzc code-quality || { echo "FAIL: zzc code-quality"; teardown_test; return 1; }
    assert_file_exists ".pre-commit-config.yaml" "code-quality: config installed"
    assert_true "grep -q 'lintr' .pre-commit-config.yaml"  "code-quality: lintr hook present"
    assert_true "grep -q 'style-files' .pre-commit-config.yaml" "code-quality: styler hook present"
    # Validation toggle: the level is unchanged (init repo is L0).
    assert_equals "L0" "$(_status_level)" "code-quality: level unchanged (validation, not capture)"

    _zzc rm code-quality
    assert_false "[[ -f .pre-commit-config.yaml ]]" "code-quality: removed by rm"

    teardown_test
}

##############################################################################
# zzc toggle: interactive view-and-change. Driven here through the zzc_read
# fallback by piping answers (ACCEPT_DEFAULTS is NOT set, so the reads consume
# the piped input). Prompt order: backend, docker, ci, data, code-quality,
# then a confirm.
##############################################################################

# Run zzc toggle with the given newline-separated answers; echo its exit code.
# Give the generated FROM line a digest, so the tests below do not depend on
# whether a container runtime resolved one.
_pin_from() {
    awk '/^FROM / { sub(/@.*/, "", $2); $2 = $2 "@sha256:" d } { print }' \
        d="$(printf '%064d' 0)" Dockerfile > Dockerfile.tmp
    mv Dockerfile.tmp Dockerfile
}

# Write the stamp the way 'zzc verify --full' does, in a subshell so the
# modules do not leak into the suite.
_stamp() {
    (
        source "$ZZCOLLAB_ROOT/modules/status.sh"
        source "$ZZCOLLAB_ROOT/modules/verify.sh"
        _vrf_stamp_verified "2026-01-01T00:00:00Z"
    )
}

# L2 means pinned: a container definition whose base can move, or that names
# no image, leaves the project at the level its package backend reaches.
test_level_requires_pinned_environment() {
    setup_test
    mkdir -p p && cd p
    touch .zzcollab
    printf 'FROM rocker/r-ver:4.6.0\n' > Dockerfile
    assert_equals "L0" "$(_status_level)" "pin: tag-only base is not L2"
    printf '{"R":{"Version":"4.6.0"},"Packages":{}}\n' > renv.lock
    assert_equals "L1" "$(_status_level)" "pin: tag-only base with renv is L1"
    : > Dockerfile
    assert_equals "L1" "$(_status_level)" "pin: an empty Dockerfile still reports"
    printf 'FROM rocker/r-ver:4.6.0\n' > Dockerfile
    _pin_from
    assert_equals "L2" "$(_status_level)" "pin: digest-pinned base is L2"
    printf 'FROM a@sha256:%064d AS build\nFROM ubuntu:latest\n' 0 > Dockerfile
    assert_equals "L1" "$(_status_level)" "pin: every external stage must be pinned"
    printf 'FROM a@sha256:%064d AS build\nFROM build\n' 0 > Dockerfile
    assert_equals "L2" "$(_status_level)" "pin: a stage reference is not external"
    printf 'ARG B=a@sha256:%064d\nFROM --platform=linux/amd64 ${B}\n' 0 > Dockerfile
    assert_equals "L2" "$(_status_level)" "pin: an ARG default is resolved"
    printf 'ARG B=a\nFROM ${B}:1\n' > Dockerfile
    assert_equals "L1" "$(_status_level)" "pin: an ARG tag is not a pin"

    rm -f Dockerfile renv.lock
    printf '{ inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-24.11"; }\n' > flake.nix
    assert_equals "L0" "$(_status_level)" "pin: a flake without a lock is not L2"
    printf '{"nodes":{"nixpkgs":{"locked":{"narHash":"sha256-x"}}}}\n' > flake.lock
    assert_equals "L2" "$(_status_level)" "pin: a locked flake is L2"
    rm -f flake.nix flake.lock
    printf 'import (fetchTarball "https://github.com/rstats-on-nix/nixpkgs/archive/2026-01-02.tar.gz")\n' > default.nix
    assert_equals "L2" "$(_status_level)" "pin: a dated rix snapshot is L2"
    teardown_test
}

# The stamp covers specific files: a stamp without their hash, or files edited
# since, must not be reported as L3.
test_l3_bound_to_certified_files() {
    setup_test
    mkdir -p p/R p/inst/tinytest && cd p
    touch .zzcollab .zzcollab-state
    printf 'FROM rocker/r-ver:4.6.0\n' > Dockerfile
    _pin_from
    printf 'f <- function() 1\n' > R/f.R
    printf 'expect_equal(f(), 1)\n' > inst/tinytest/test-baseline.R

    echo "verified=2026-01-01T00:00:00Z" >> .zzcollab-state
    assert_equals "L2" "$(_status_level)" "stamp: a hand-written stamp is not L3"
    _stamp
    assert_equals "L3" "$(_status_level)" "stamp: a hashed stamp is L3"
    printf 'f <- function() 2\n' > R/f.R
    assert_equals "L2" "$(_status_level)" "stamp: edited package code withdraws L3"
    printf 'f <- function() 1\n' > R/f.R
    assert_equals "L3" "$(_status_level)" "stamp: restored code matches again"
    printf 'expect_true(TRUE)\n' > inst/tinytest/test-baseline.R
    assert_equals "L2" "$(_status_level)" "stamp: an edited baseline withdraws L3"
    teardown_test
}

# An L3 stamp certifies a pinned environment that was rebuilt and tested.
# Removing that environment must withdraw the claim, and status must never
# report L3 on top of a level below L2.
test_l3_withdrawn_when_environment_removed() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    _zzc renv || { echo "FAIL: renv"; teardown_test; return 1; }
    _zzc docker --profile analysis || { echo "FAIL: docker"; teardown_test; return 1; }
    _pin_from
    _stamp
    assert_equals "L3" "$(_status_level)" "L3: a stamped L2 workspace reports L3"

    _zzc rm docker
    assert_equals "L1" "$(_status_level)" "L3: rm docker withdraws L3"
    assert_false "grep -q '^verified=' .zzcollab-state" "L3: rm docker clears the stamp"

    # A stamp left below L2 (an older zzcollab, or a hand-deleted Dockerfile)
    # is not reported as L3 either.
    echo "verified=2026-01-01T00:00:00Z" >> .zzcollab-state
    assert_equals "L1" "$(_status_level)" "L3: a stale stamp below L2 is not L3"

    teardown_test
}

# PPM publishes a day's snapshot only later that day, so a generated
# Dockerfile must default to yesterday's snapshot, never today's.
test_ppm_snapshot_defaults_to_yesterday() {
    setup_test
    _seed_config
    cd proj
    unset PPM_SNAPSHOT
    # The one-step scaffold substitutes template variables before it
    # generates the Dockerfile, which is where today's date leaked in.
    _zzc minimal --yes --no-build || { echo "FAIL: scaffold"; teardown_test; return 1; }
    local today yesterday
    today=$(date +%Y-%m-%d)
    yesterday=$(date -d '1 day ago' +%Y-%m-%d 2>/dev/null || date -v-1d +%Y-%m-%d)
    assert_false "grep -q '/$today\"' Dockerfile" "ppm: no snapshot for today"
    assert_true "grep -q '/$yesterday' Dockerfile" "ppm: yesterday's snapshot used"
    teardown_test
}

# Piped answers for the wizard's non-tty fallback, in its prompt order
# (run_feature_wizard in modules/toggle.sh): backend, forge, then one on/off
# prompt per feature. Init mode asks for the archetype first and adds the git
# prompt after validate-fix; global mode has no confirm step. A prompt not
# named gets an empty line, which keeps its default, so a test names only the
# answers it cares about and a new prompt needs one edit here.
#   _wizard_answers toggle data=on code-quality=on confirm=y
_WIZARD_PROMPTS=(backend forge docker ci data code-quality tests cloud
    languageserver validate-strict validate-fix)
_wizard_answers() {
    local mode="$1"; shift
    local -a order=("${_WIZARD_PROMPTS[@]}")
    case "$mode" in
        init)   order=(archetype "${order[@]}" git confirm) ;;
        toggle) order+=(confirm) ;;
        global) ;;
        *) echo "FAIL: _wizard_answers: unknown mode '$mode'" >&2; return 1 ;;
    esac
    local kv key val known
    for kv in "$@"; do
        known=false
        for key in "${order[@]}"; do
            [[ "${kv%%=*}" == "$key" ]] && known=true
        done
        [[ "$known" == true ]] \
            || { echo "FAIL: _wizard_answers: no '${kv%%=*}' prompt in $mode mode" >&2; return 1; }
    done
    for key in "${order[@]}"; do
        val=""
        for kv in "$@"; do
            [[ "${kv%%=*}" == "$key" ]] && val="${kv#*=}"
        done
        printf '%s\n' "$val"
    done
}

# Run 'zzc toggle' with the named answers; echoes its exit status.
_toggle_with() {
    _wizard_answers toggle "$@" \
        | ZZCOLLAB_NO_BUILD=true bash "$ZZCOLLAB_SH" toggle > /dev/null 2>&1
    echo $?
}

# Run 'zzc toggle --global' (from the current directory) with the answers.
_toggle_global_with() {
    _wizard_answers global "$@" \
        | ZZCOLLAB_NO_BUILD=true bash "$ZZCOLLAB_SH" toggle --global > /dev/null 2>&1
}

# Run an interactive 'zzc init --force' with the named answers.
_init_wizard_with() {
    _wizard_answers init "$@" \
        | ZZCOLLAB_NO_BUILD=true bash "$ZZCOLLAB_SH" init --force > /dev/null 2>&1
}

test_toggle_noop_makes_no_changes() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    # Keep every prompt at its default; with nothing to change, the confirm
    # step is never reached.
    assert_equals "0" "$(_toggle_with)" "toggle: no-op exits 0"
    assert_false "[[ -f data-manifest.sha256 ]]"  "toggle: no-op created no manifest"
    assert_false "[[ -f .pre-commit-config.yaml ]]" "toggle: no-op installed no pre-commit"

    teardown_test
}

test_toggle_enables_features() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    echo "immutable row" > analysis/data/raw_data/d.csv

    _toggle_with data=on code-quality=on confirm=y > /dev/null

    assert_file_exists "data-manifest.sha256"   "toggle: enabled data integrity"
    assert_file_exists ".pre-commit-config.yaml" "toggle: enabled code quality"

    teardown_test
}

test_toggle_enables_tests_and_cloud() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    # init scaffolds both; start from off so the enable is observable.
    rm -rf inst/tinytest tests/tinytest.R .devcontainer .binder

    _toggle_with tests=on cloud=on confirm=y > /dev/null

    assert_dir_exists  "inst/tinytest"                   "toggle: enabled unit tests"
    assert_file_exists ".devcontainer/devcontainer.json" "toggle: enabled cloud launch"

    teardown_test
}

##############################################################################
# Unit-testing and cloud-launch toggles (validation features; detected by
# status, now with add/remove commands).
##############################################################################

test_toggle_unit_tests() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    # init scaffolds tinytest; start from off.
    rm -rf inst/tinytest tests/tinytest.R
    assert_false "[[ -d inst/tinytest ]]" "tests: starts off"

    _zzc tests || { echo "FAIL: zzc tests"; teardown_test; return 1; }
    assert_dir_exists  "inst/tinytest"    "tests: inst/tinytest scaffolded"
    assert_file_exists "tests/tinytest.R" "tests: runner scaffolded"

    _zzc rm tests
    assert_false "[[ -d inst/tinytest ]]" "tests: removed by rm tests"

    teardown_test
}

test_toggle_cloud_devcontainer() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    rm -rf .devcontainer .binder

    _zzc cloud || { echo "FAIL: zzc cloud"; teardown_test; return 1; }
    assert_file_exists ".devcontainer/devcontainer.json" "cloud: devcontainer scaffolded"

    _zzc rm cloud
    assert_false "[[ -d .devcontainer ]]" "cloud: removed by rm cloud"

    teardown_test
}

##############################################################################
# init/toggle unification: cmd_init's Phase 3 is run_feature_wizard in init
# mode. Interactively it recommends renv + Docker; accepting the defaults
# builds L2. (Accept-defaults init skipping to L0 is covered by every other
# test, which inits non-interactively.)
##############################################################################

test_init_wizard_recommends_renv_docker() {
    setup_test
    _seed_config
    cd proj
    # Interactive (no ACCEPT_DEFAULTS), no build: every prompt kept at its
    # default (archetype analysis, backend renv, Docker on), confirm y.
    _init_wizard_with confirm=y

    assert_file_exists "renv.lock"  "init wizard: recommended renv enabled"
    assert_file_exists "Dockerfile" "init wizard: recommended Docker enabled"

    teardown_test
}

##############################################################################
# Section 12.3 couplings/nudges enforced by the wizard.
##############################################################################

# Enabling CI when no report exists offers to scaffold one (answered yes here).
test_coupling_render_scaffolds_report() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    rm -rf .github/workflows
    # Default init scaffolds analysis/report/index.qmd, which zzc_has_report
    # counts as a report; clear the whole report directory.
    rm -rf analysis/report
    find analysis -name 'report.Rmd' -delete 2>/dev/null
    assert_false "[[ -n \"\$(find analysis -name report.Rmd)\" ]]" "coupling: no report to start"

    # CI on and confirm, then answer y to the scaffold-report prompt that
    # follows the confirm.
    { _wizard_answers toggle ci=on confirm=y; printf 'y\n'; } \
        | ZZCOLLAB_NO_BUILD=true bash "$ZZCOLLAB_SH" toggle > /dev/null 2>&1

    assert_file_exists "analysis/report/report.Rmd" "coupling: report scaffolded on CI enable"
    # The scaffold runs before the workflows are installed, so the render
    # workflow is included.
    assert_file_exists ".github/workflows/render-report.yml" \
        "coupling: render workflow installed with the scaffolded report"

    teardown_test
}

# Choosing renv while leaving Docker off surfaces the L1/L2 nudge.
test_coupling_renv_docker_nudge() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    local out
    # backend renv, docker off, decline the confirm (no changes).
    out=$(_wizard_answers toggle backend=renv docker=off confirm=n \
        | ZZCOLLAB_NO_BUILD=true bash "$ZZCOLLAB_SH" toggle 2>&1)
    echo "$out" | grep -q "renv pins packages" \
        || { echo "FAIL: renv/Docker nudge not shown"; teardown_test; return 1; }

    teardown_test
}

##############################################################################
# zzc toggle --global: edits the new-project feature defaults in config,
# which the init wizard then honours. No project artifacts change.
##############################################################################

test_toggle_global_writes_config() {
    setup_test
    _seed_config
    # global mode needs no workspace; run from the temp root.
    _toggle_global_with backend=renv docker=off data=on

    assert_equals "off" "$(bash "$ZZCOLLAB_SH" config get features-docker 2>/dev/null)" \
        "global: docker default saved"
    assert_equals "on" "$(bash "$ZZCOLLAB_SH" config get features-data 2>/dev/null)" \
        "global: data default saved"

    teardown_test
}

test_toggle_global_affects_init() {
    setup_test
    _seed_config
    # Set the global Docker default off, keep the rest at recommendation.
    _toggle_global_with docker=off

    cd proj
    # Interactive init accepting defaults (renv recommended on, Docker now off
    # from the global default).
    _init_wizard_with confirm=y

    assert_file_exists "renv.lock"            "global->init: renv still recommended"
    assert_false "[[ -f Dockerfile ]]"        "global->init: Docker default off honoured"

    teardown_test
}

##############################################################################
# Nix backend: mutually exclusive with renv; flake.nix is the presence signal
# (status reports backend nix at L2). Nix is not evaluated here (no nix).
##############################################################################

test_nix_backend_add_remove() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    _zzc nix || { echo "FAIL: zzc nix"; teardown_test; return 1; }
    assert_file_exists "flake.nix" "nix: flake.nix created"
    # The starter flake tracks a branch; only flake.lock names a revision.
    assert_equals "L0" "$(_status_level)" "nix: an unlocked flake is not L2"
    printf '{"nodes":{"nixpkgs":{"locked":{"narHash":"sha256-x"}}}}\n' > flake.lock
    assert_equals "L2" "$(_status_level)" "nix: level L2 (env pinned without container)"

    _zzc rm nix
    assert_false "[[ -f flake.nix ]]" "nix: flake.nix removed"

    teardown_test
}

test_nix_renv_mutually_exclusive() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    _zzc renv || { echo "FAIL: renv"; teardown_test; return 1; }

    # zzc nix must refuse while renv.lock is present (single-select backend).
    _zzc nix
    assert_false "[[ -f flake.nix ]]" "nix: refused while renv.lock present"
    assert_file_exists "renv.lock" "nix: renv.lock untouched by refused nix"

    teardown_test
}

test_toggle_backend_renv_to_nix() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    _zzc renv || { echo "FAIL: renv"; teardown_test; return 1; }

    _toggle_with backend=nix confirm=y > /dev/null

    assert_file_exists "flake.nix"        "toggle: switched to nix"
    assert_false "[[ -f renv.lock ]]"     "toggle: renv removed (backends exclusive)"

    teardown_test
}

##############################################################################
# Explicit 'zzc add <feature>' form, symmetric with 'zzc rm <feature>'.
##############################################################################

test_add_form_routes_to_features() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    echo "row" > analysis/data/raw_data/d.csv

    _zzc add data         || { echo "FAIL: add data"; teardown_test; return 1; }
    _zzc add code-quality || { echo "FAIL: add code-quality"; teardown_test; return 1; }
    assert_file_exists "data-manifest.sha256"    "add: data routed"
    assert_file_exists ".pre-commit-config.yaml" "add: code-quality routed"

    # add/rm are inverses.
    _zzc rm data
    assert_false "[[ -f data-manifest.sha256 ]]" "add/rm: symmetric"

    teardown_test
}

test_add_unknown_feature_fails() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }
    local rc=0
    ZZCOLLAB_NO_BUILD=true bash "$ZZCOLLAB_SH" add bogus > /dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" "add: unknown feature exits non-zero"
    teardown_test
}

##############################################################################
# Container-runtime parameter (Podman). The Makefile uses $(CONTAINER_RUNTIME)
# for run commands, defaulting to the configured docker.runtime (else docker),
# overridable with `make CONTAINER_RUNTIME=...`.
##############################################################################

test_runtime_makefile_parameterised() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    assert_true "grep -q 'CONTAINER_RUNTIME ?= docker' Makefile" "runtime: default docker baked"
    assert_true "grep -q '[$][(]CONTAINER_RUNTIME[)] run' Makefile" "runtime: run uses the variable"
    assert_false "grep -qE '^[[:space:]]*docker run' Makefile" "runtime: no bare 'docker run' left"
    # Local image management (rmi) is runtime-aware too; multi-arch team
    # publishing (buildx) stays docker-specific.
    assert_true "grep -q '[$][(]CONTAINER_RUNTIME[)] rmi' Makefile" "runtime: docker-clean uses the variable"

    teardown_test
}

test_runtime_config_default_podman() {
    setup_test
    _seed_config
    # Configure podman as the default before generating the project.
    bash "$ZZCOLLAB_SH" config set docker-runtime podman > /dev/null 2>&1
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    assert_true "grep -q 'CONTAINER_RUNTIME ?= podman' Makefile" "runtime: configured podman baked as default"

    teardown_test
}

test_runtime_rejects_unknown() {
    setup_test
    _seed_config
    local rc=0
    bash "$ZZCOLLAB_SH" config set docker-runtime singularity > /dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" "runtime: unknown value rejected (valid: docker, podman, apptainer)"
    teardown_test
}

##############################################################################
# Archetype axis (init-time scaffolding parameter, plan §9.4). Determines
# whether a report exists (the render gate) and is recorded in .zzcollab-state.
##############################################################################

test_archetype_report_vs_package() {
    setup_test
    _seed_config
    # manuscript/analysis/blog scaffold a report; package/simulation do not.
    ( cd proj && _zzc init --force --archetype manuscript ) \
        || { echo "FAIL: init manuscript"; teardown_test; return 1; }
    assert_file_exists "proj/analysis/report/report.Rmd" "archetype: manuscript has a report"

    rm -rf proj && mkdir proj
    ( cd proj && _zzc init --force --archetype package ) \
        || { echo "FAIL: init package"; teardown_test; return 1; }
    assert_false "[[ -f proj/analysis/report/report.Rmd ]]" "archetype: package has no report"

    teardown_test
}

test_archetype_simulation_starter() {
    setup_test
    _seed_config
    ( cd proj && _zzc init --force --archetype simulation ) \
        || { echo "FAIL: init simulation"; teardown_test; return 1; }
    assert_file_exists "proj/analysis/scripts/simulation.R" "archetype: simulation starter scaffolded"
    assert_false "[[ -f proj/analysis/report/report.Rmd ]]" "archetype: simulation has no report"
    assert_equals "simulation" "$(cd proj && _state_get archetype)" "archetype: recorded in state"

    teardown_test
}

test_archetype_preserved_across_docker() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force --archetype package || { echo "FAIL: init"; teardown_test; return 1; }
    _zzc docker --profile analysis        || { echo "FAIL: docker"; teardown_test; return 1; }
    assert_equals "package" "$(_state_get archetype)" "archetype: preserved across Dockerfile regeneration"
    teardown_test
}

test_archetype_invalid_rejected() {
    setup_test
    _seed_config
    local rc=0
    bash "$ZZCOLLAB_SH" config set archetype bogus > /dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" "archetype: invalid value rejected"
    teardown_test
}

##############################################################################
# Nix Makefile wiring: host R targets run via `nix develop -c` when a flake is
# present, on the host otherwise. Verified by `make -n` (no nix toolchain run).
##############################################################################

test_nix_makefile_wiring() {
    command -v make >/dev/null 2>&1 || { echo "SKIP: make not available"; return 0; }
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    # Host backend: bare R.
    make -n test 2>/dev/null | grep -qE '^[[:space:]]*R --quiet' \
        || { echo "FAIL: host target not bare R"; teardown_test; return 1; }

    # Nix backend: same target wrapped in nix develop -c.
    _zzc nix || { echo "FAIL: zzc nix"; teardown_test; return 1; }
    make -n test 2>/dev/null | grep -q 'nix develop -c R' \
        || { echo "FAIL: nix target not via nix develop"; teardown_test; return 1; }

    teardown_test
}

##############################################################################
# Archetype depth: interactive init prompt and a distinct blog layout.
##############################################################################

test_archetype_blog_layout() {
    setup_test
    _seed_config
    ( cd proj && _zzc init --force --archetype blog ) \
        || { echo "FAIL: init blog"; teardown_test; return 1; }
    # A blog workspace is a single-post compendium: the post is
    # analysis/report/index.qmd, surfaced at the root through a symlink.
    assert_file_exists "proj/analysis/report/index.qmd" "blog: post scaffolded"
    assert_true "[[ -L proj/index.qmd ]]" "blog: post surfaced at the root"
    teardown_test
}

test_archetype_interactive_prompt() {
    setup_test
    _seed_config
    cd proj
    # Not accept-defaults, so the archetype prompt fires. Answer 'blog' and
    # decline the feature confirm so no features change.
    _init_wizard_with archetype=blog confirm=n

    assert_equals "blog" "$(_state_get archetype)" "interactive: archetype from prompt"
    # analysis also scaffolds analysis/report/index.qmd; only blog surfaces it
    # at the root and installs blog-render.yml.
    assert_true "[[ -L index.qmd ]]" "interactive: blog layout applied"
    assert_file_exists ".github/workflows/blog-render.yml" "interactive: blog render workflow"

    teardown_test
}

##############################################################################
# Blog post-rendering: the render workflow collects analysis/posts/*.Rmd in
# addition to report.Rmd (template-level check; the workflow is unrunnable here).
##############################################################################

test_blog_render_workflow_includes_posts() {
    local wf="$ZZCOLLAB_ROOT/templates/workflows/render-report.yml"
    assert_file_exists "$wf" "render workflow template present"
    # All three render branches (nix/docker/host) must collect posts.
    local n
    n=$(grep -c 'list.files("analysis/posts"' "$wf")
    assert_equals "3" "$n" "render: posts collected in all three backend branches"
}

##############################################################################
# Apptainer runtime: a SIF built from the project image, run via apptainer
# exec/shell (no --platform). Verified by config + `make -n` (no apptainer run).
##############################################################################

test_apptainer_config_accepted() {
    setup_test
    _seed_config
    bash "$ZZCOLLAB_SH" config set docker-runtime apptainer > /dev/null 2>&1
    assert_equals "apptainer" "$(bash "$ZZCOLLAB_SH" config get docker-runtime 2>/dev/null)" \
        "apptainer: accepted as a runtime"
    teardown_test
}

test_apptainer_makefile_wiring() {
    command -v make >/dev/null 2>&1 || { echo "SKIP: make not available"; return 0; }
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    # run targets exec the SIF under the apptainer runtime
    make CONTAINER_RUNTIME=apptainer -n docker-document 2>/dev/null \
        | grep -q 'apptainer exec .*env\.sif' \
        || { echo "FAIL: docker-document not via apptainer exec"; teardown_test; return 1; }
    # the SIF build target uses apptainer build
    make -n sif 2>/dev/null | grep -q 'apptainer build env.sif' \
        || { echo "FAIL: sif target missing"; teardown_test; return 1; }

    teardown_test
}

##############################################################################
# r-package.yml Nix path: a detect job routes to a container check (non-nix) or
# a nix check job that runs R CMD check in `nix develop` (template-level check).
##############################################################################

test_rpackage_nix_check_job() {
    local wf="$ZZCOLLAB_ROOT/templates/workflows/r-package.yml"
    assert_file_exists "$wf" "r-package workflow template present"
    grep -q '^  check-nix:' "$wf" \
        || { echo "FAIL: no check-nix job"; return 1; }
    grep -q 'nix develop -c' "$wf" \
        || { echo "FAIL: nix check does not use nix develop"; return 1; }
    # The container check must be gated off for the nix backend.
    grep -q "nix != 'true'" "$wf" \
        || { echo "FAIL: container check not gated against nix"; return 1; }
}

##############################################################################
# Dependency-validation toggles (zzrenvcheck strict / auto-fix) ride the same
# gum checklist. They are config (not artifacts): project mode persists them
# project-local; global mode persists user-level. `zzc validate` reads them.
##############################################################################

test_toggle_validate_persists_project_local() {
    setup_test
    _seed_config
    cd proj
    _zzc init --force || { echo "FAIL: init"; teardown_test; return 1; }

    # Config (not artifacts), so it persists to the project config.
    _toggle_with validate-strict=off validate-fix=on confirm=y > /dev/null

    assert_equals "false" "$(bash "$ZZCOLLAB_SH" config get validate-strict 2>/dev/null)" \
        "toggle: validate-strict off persisted project-local"
    assert_equals "true" "$(bash "$ZZCOLLAB_SH" config get validate-fix 2>/dev/null)" \
        "toggle: validate-fix on persisted project-local"

    teardown_test
}

test_toggle_validate_global_persists_user_level() {
    setup_test
    _seed_config
    # global mode, no workspace.
    _toggle_global_with validate-fix=on

    assert_equals "true" "$(bash "$ZZCOLLAB_SH" config get validate-fix 2>/dev/null)" \
        "global: validate-fix default saved user-level"

    teardown_test
}

##############################################################################
# RUN ALL TESTS
##############################################################################

run_test_suite
