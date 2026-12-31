#!/usr/bin/env bash
##############################################################################
# status.sh - `zzc status`: read-only, presence-driven feature report
#
# Phase 0 of the reproducibility-toggle plan (docs/, local). The artifacts in
# the project directory are the single source of truth for which features are
# on; this command detects them, computes the reproducibility level, and
# prints the result alongside the user-global defaults. It is strictly
# read-only: it creates, deletes, and modifies nothing.
#
# Depends on lib/core.sh (log_*, has_gum) and modules/config.sh (load_config,
# CONFIG_* state). Sourced by zzcollab.sh.
##############################################################################

# Detect the package backend from artifact presence.
# Echoes one of: renv | nix | none | conflict
_zzc_detect_backend() {
    local d="${1:-.}"
    local has_renv=false has_nix=false
    [[ -f "$d/renv.lock" ]] && has_renv=true
    { [[ -f "$d/flake.nix" ]] || [[ -f "$d/default.nix" ]]; } && has_nix=true
    if [[ "$has_renv" == true && "$has_nix" == true ]]; then
        echo "conflict"
    elif [[ "$has_renv" == true ]]; then
        echo "renv"
    elif [[ "$has_nix" == true ]]; then
        echo "nix"
    else
        echo "none"
    fi
}

# Is every external base image in the Dockerfile pinned by digest?
# A tag can be moved to a different image, so only name@sha256:<64 hex>
# counts. 'scratch' and references to an earlier build stage are not external.
# An ARG in a FROM line is resolved from its default; one without a usable
# default leaves the base unknown, which is reported as unpinned.
# Returns 0 (pinned) or 1 (unpinned, no FROM line, or no Dockerfile).
_zzc_dockerfile_pinned() {
    local df="${1:-.}/Dockerfile"
    [[ -f "$df" ]] || return 1
    awk '
        toupper($1) == "ARG" && !seen_from {
            eq = index($2, "=")
            if (eq) {
                v = substr($2, eq + 1); gsub(/["\047]/, "", v)
                arg[substr($2, 1, eq - 1)] = v
            }
        }
        toupper($1) == "FROM" {
            seen_from = 1
            i = 2
            while ($i ~ /^--/) i++
            ref = $i
            for (k in arg) {
                gsub("[$][{]" k "[}]", arg[k], ref)
                gsub("[$]" k "($|[^A-Za-z0-9_])", arg[k] "&", ref)
                sub("[$]" k, "", ref)
            }
            if (!(ref in stage) && ref != "scratch") {
                external++
                n = split(ref, part, "@sha256:")
                if (n != 2 || length(part[2]) != 64 || part[2] ~ /[^0-9a-f]/)
                    bad = 1
            }
            if (toupper($(i + 1)) == "AS") stage[$(i + 2)] = 1
        }
        END { exit (external > 0 && !bad) ? 0 : 1 }
    ' "$df"
}

# Does the Nix backend name an exact nixpkgs revision? flake.nix alone tracks
# a branch; flake.lock records the revision and its hash. A default.nix has no
# lock file, so it counts when it names a 40-character commit or a dated
# rstats-on-nix snapshot, the form rix writes.
_zzc_nix_pinned() {
    local d="${1:-.}"
    if [[ -f "$d/flake.nix" ]]; then
        grep -q '"narHash"' "$d/flake.lock" 2>/dev/null
        return
    fi
    grep -Eq '(^|[^0-9a-f])[0-9a-f]{40}([^0-9a-f]|$)|rstats-on-nix/nixpkgs/archive/[0-9]{4}-[0-9]{2}-[0-9]{2}' \
        "$d/default.nix" 2>/dev/null
}

# Hash of the files an L3 verification certifies: the environment, the package
# versions, the session configuration, the package code and the tests with
# their recorded values. 'zzc verify --full' records it beside the stamp and
# 'zzc status' compares it, so editing any of them withdraws L3. It detects
# change; it is not a signature, and a determined author can recompute it.
_zzc_verified_hash() {
    local d="${1:-.}"
    (
        cd "$d" || exit 1
        {
            for f in Dockerfile renv.lock DESCRIPTION .Rprofile; do
                [[ -f "$f" ]] && printf '%s\n' "$f"
            done
            for f in R inst/tinytest; do
                [[ -d "$f" ]] && find "$f" -type f ! -name '.DS_Store'
            done
            true
        } | LC_ALL=C sort | while IFS= read -r f; do
            printf '%s ' "$f"
            shasum -a 256 < "$f"
        done | shasum -a 256 | awk '{print $1}'
    )
}

# Compute the reproducibility level from the two capture axes.
# Args: <backend> <environment pinned|unpinned|off>. Echoes L0 | L1 | L2.
# L2 needs an environment that is pinned, not merely declared: an unpinned
# one adds nothing to the level that the package backend reaches by itself.
# L3 (verified) is not presence-detectable and is reported separately.
_zzc_compute_level() {
    local backend="$1" environment="$2"
    if [[ "$environment" == "pinned" ]]; then
        echo "L2"
    elif [[ "$backend" == "renv" ]]; then
        echo "L1"          # packages pinned, environment not
    else
        echo "L0"          # locatable only
    fi
}

# Write the generator state record (key=value, dependency-free; never
# hand-edited). Overwrites .zzcollab-state in the current directory. All keys
# are always written so the schema stays stable; callers pass empty strings for
# fields they do not know (e.g. cmd_init has no base image yet). zzc status and
# the toggle commands read this for robust read-back instead of re-parsing the
# Dockerfile (toggle plan, Section 4).
#   $1 r_version  $2 base_image:tag  $3 base_digest  $4 ppm_snapshot
#   $5 install_mode  $6 type (optional; preserved from the existing record
#   when omitted, so Dockerfile regeneration does not drop it)
#   $7 pdf (optional; preserved the same way. Recording it matters because
#   'zzc docker' regenerates from this record: were it absent, regenerating
#   from a shell that did not load the project config would silently drop the
#   TeX toolchain from a manuscript image. Readers use _zzc_state_get, which
#   tolerates a missing key, so adding it keeps schema=1 readable by older
#   records that predate it.)
_zzc_write_state() {
    local arch="${6:-}"
    [[ -z "$arch" ]] && arch=$(_zzc_state_get type .)
    [[ -z "$arch" ]] && arch=$(_zzc_state_get archetype .)
    # No record yet (a project created by a bare command): use the type the
    # project config declares, so the first state record is not blank.
    [[ -z "$arch" ]] && arch="${CONFIG_ARCHETYPE:-}"
    local pdf="${7:-}"
    # An explicit pdf setting in config is what generation used, so record
    # it; otherwise the state kept the previous value after an override.
    [[ -z "$pdf" && -n "${CONFIG_PDF:-}" ]] && pdf="$(get_needs_pdf 2>/dev/null || true)"
    [[ -z "$pdf" && -f .zzcollab-state ]] && \
        pdf=$(grep -m1 '^pdf=' .zzcollab-state 2>/dev/null | cut -d= -f2- || true)
    [[ -z "$pdf" ]] && pdf="$(get_needs_pdf 2>/dev/null || true)"
    {
        echo "schema=1"
        echo "template_version=${ZZCOLLAB_TEMPLATE_VERSION:-unknown}"
        echo "r_version=${1:-}"
        echo "base_image=${2:-}"
        echo "base_digest=${3:-}"
        echo "ppm_snapshot=${4:-}"
        echo "install_mode=${5:-}"
        echo "type=${arch}"
        # archetype= is the pre-0.5 name of type=, still written so an older
        # zzcollab reading this record keeps the project's type.
        echo "archetype=${arch}"
        echo "pdf=${pdf}"
        echo "generated=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } > .zzcollab-state
}

# Read a key from the generator-written .zzcollab-state record (key=value,
# dependency-free). Echoes the value, or nothing if absent. Always returns 0:
# a missing key makes grep exit nonzero, which under `set -o pipefail` would
# otherwise abort an assignment in a `set -e` caller (e.g. optional keys like
# `verified`).
_zzc_state_get() {
    local key="$1" d="${2:-.}"
    [[ -f "$d/.zzcollab-state" ]] || return 0
    grep -m1 "^${key}=" "$d/.zzcollab-state" 2>/dev/null | cut -d= -f2- || true
}

# Read the base image from a Dockerfile's FROM line. Fallback for older repos
# that predate .zzcollab-state; the state record is preferred.
_zzc_base_from_dockerfile() {
    local d="${1:-.}"
    [[ -f "$d/Dockerfile" ]] || return 0
    # A Dockerfile without FROM must not end a caller running under set -e.
    grep -m1 '^FROM ' "$d/Dockerfile" 2>/dev/null | awk '{print $2}' || true
}

# Print "on" or "off" for a presence test, padded.
_zzc_onoff() { [[ "$1" == true ]] && echo "on " || echo "off"; }

# cmd_status [dir] - print the global and local feature report.
cmd_status() {
    local d="${1:-.}"

    # A zzcollab workspace is marked by the .zzcollab file or, for older
    # projects, by a DESCRIPTION beside a Makefile.
    if [[ ! -f "$d/.zzcollab" && ! ( -f "$d/DESCRIPTION" && -f "$d/Makefile" ) ]]; then
        log_error "Not a zzcollab workspace (no .zzcollab marker or DESCRIPTION)."
        log_info  "Run 'zzc init' here, or cd into a compendium."
        return 1
    fi

    # --- Global tier: defaults for new projects -----------------------------
    # config_get triggers a guarded load_config; degrade quietly if yq or the
    # user config is absent.
    local g_profile g_account g_registry
    g_profile=$(config_get profile_name 2>/dev/null || true)
    g_account=$(config_get dockerhub_account 2>/dev/null || true)
    [[ -z "$g_profile" ]] && g_profile="${CONFIG_DOCKER_DEFAULT_PROFILE:-${CONFIG_PROFILE_NAME:-}}"
    [[ -z "$g_account" ]] && g_account="${CONFIG_DOCKERHUB_ACCOUNT:-}"
    # Registry: configured value, else the forge-aware default cmd_dockerhub
    # uses (GitLab CR when forge=gitlab, Docker Hub otherwise). Previously this
    # printed a hardcoded literal that ignored the configuration.
    g_registry="${CONFIG_DOCKER_REGISTRY:-}"
    if [[ -z "$g_registry" ]]; then
        [[ "${CONFIG_FORGE:-github}" == gitlab ]] && g_registry="registry.gitlab.com" || g_registry="docker.io"
    fi

    echo ""
    echo "GLOBAL  ${CONFIG_USER:-~/.zzcollab/config.yaml}   (defaults for new projects)"
    printf "  %-14s %s\n" "profile"  "${g_profile:-(unset)}"
    printf "  %-14s %s\n" "registry" "$g_registry"
    printf "  %-14s %s\n" "dockerhub" "${g_account:-(unset)}"
    printf "  %-14s %s\n" "runtime"  "${CONFIG_DOCKER_RUNTIME:-docker}"
    printf "  %-14s %s\n" "validate" "strict=${CONFIG_VALIDATE_STRICT:-true}  fix=${CONFIG_VALIDATE_FIX:-false}"

    # --- Local tier: live state from artifact presence ----------------------
    local backend docker_on ci_check ci_render tests data quality dev binder workspace git_on
    backend=$(_zzc_detect_backend "$d")
    [[ -f "$d/Dockerfile" ]] && docker_on=on || docker_on=off
    # GitLab carries check and render in one .gitlab-ci.yml, so both report on
    # when it is present; GitHub keeps the per-workflow distinction.
    if [[ "$(zzc_ci_forge "$d")" == gitlab ]]; then
        ci_check=true; ci_render=true
    else
        [[ -f "$d/.github/workflows/r-package.yml" ]]     && ci_check=true  || ci_check=false
        [[ -f "$d/.github/workflows/render-report.yml" ]] && ci_render=true || ci_render=false
    fi
    # render-report.yml is expected only when a report exists (zzc_has_report),
    # so "off" with no report is the intended state, distinct from a report
    # whose render workflow is missing. GitLab's single pipeline is left as is.
    local ci_render_label
    ci_render_label=$(_zzc_onoff "$ci_render")
    if [[ "$(zzc_ci_forge "$d")" != gitlab ]] && ! zzc_has_report "$d"; then
        if [[ "$ci_render" == true ]]; then
            ci_render_label="on  (no report: unneeded)"
        else
            ci_render_label="off (no report)"
        fi
    fi
    [[ -d "$d/inst/tinytest" ]]        && tests=true  || tests=false
    [[ -f "$d/data-manifest.sha256" ]] && data=true   || data=false
    [[ -f "$d/.pre-commit-config.yaml" ]] && quality=true || quality=false
    [[ -d "$d/.devcontainer" ]]        && dev=true       || dev=false
    [[ -d "$d/.binder" ]]              && binder=true    || binder=false
    [[ -f "$d/.devfile.yaml" ]]        && workspace=true || workspace=false
    [[ -d "$d/.git" ]]                 && git_on=true  || git_on=false

    local level base digest mode src verified
    # With both a container and Nix present, either pinned one suffices.
    local environment=off env_note=""
    if [[ "$docker_on" == on ]]; then
        if _zzc_dockerfile_pinned "$d"; then
            environment=pinned
        else
            environment=unpinned
            env_note="the Dockerfile base image has no sha256 digest"
        fi
    fi
    if [[ "$environment" != pinned && "$backend" == nix ]]; then
        if _zzc_nix_pinned "$d"; then
            environment=pinned
            env_note=""
        else
            environment=unpinned
            env_note="${env_note:+$env_note; }the Nix file names no exact revision (run 'nix flake update')"
        fi
    fi
    level=$(_zzc_compute_level "$backend" "$environment")
    # zzc verify --full stamps this on a successful rebuild+test, with a hash
    # of the files it certified. Any later regeneration rewrites
    # .zzcollab-state without the keys, so a changed environment reverts to
    # unverified automatically; the hash covers edits made by hand. The stamp
    # certifies a pinned environment (L2); without one it is not L3.
    local verified_stale="" verified_hash
    verified=$(_zzc_state_get verified "$d")
    verified_hash=$(_zzc_state_get verified_hash "$d")
    if [[ -n "$verified" ]]; then
        if [[ "$level" != "L2" ]]; then
            verified_stale="the $verified stamp applies to a pinned environment, which is no longer present"
        elif [[ -z "$verified_hash" ]]; then
            verified_stale="the $verified stamp records no file hash; rerun 'zzc verify --full'"
        elif [[ "$verified_hash" != "$(_zzc_verified_hash "$d")" ]]; then
            verified_stale="files changed since the $verified stamp; rerun 'zzc verify --full'"
        else
            level="L3"
        fi
        [[ -n "$verified_stale" ]] && verified=""
    fi
    # Prefer the generator-written state record; fall back to grepping FROM
    # for older repos that predate .zzcollab-state.
    base=$(_zzc_state_get base_image "$d")
    digest=$(_zzc_state_get base_digest "$d")
    mode=$(_zzc_state_get install_mode "$d")
    if [[ -n "$base" ]]; then
        src=".zzcollab-state"
        [[ -n "$digest" && "$digest" != unknown ]] && base="${base}@${digest:0:14}…"
    else
        base=$(_zzc_base_from_dockerfile "$d")
        src="Dockerfile FROM (no state record)"
    fi

    local archetype
    archetype=$(_zzc_state_get type "$d")
    [[ -z "$archetype" ]] && archetype=$(_zzc_state_get archetype "$d")

    echo ""
    echo "LOCAL   $(cd "$d" && pwd)   (level: $level, verified: ${verified:-no})"
    printf "  %-14s %s\n" "type" "${archetype:-analysis}"
    # Capture axes
    if [[ "$backend" == "conflict" ]]; then
        printf "  %-14s %s\n" "backend" "CONFLICT: both renv.lock and a nix file present; resolve to one"
    else
        printf "  %-14s %s\n" "backend" "$backend  (capture)"
    fi
    # base image and install mode describe the Docker environment; suppress
    # them when Docker is off so a stale .zzcollab-state record (kept as the
    # remembered config for a later re-add) does not read as the live state.
    local env_detail=""
    if [[ "$docker_on" == on ]]; then
        env_detail="${base:+   base: $base}${mode:+   install: $mode}"
    fi
    printf "  %-14s %s\n" "environment" "docker $docker_on  (capture)${env_detail}"
    [[ -n "$env_note" ]] && \
        printf "  %-14s %s\n" "" "UNPINNED: $env_note, so L2 is not reached"
    # Validation layer
    printf "  %-14s %s\n" "CI check"   "$(_zzc_onoff "$ci_check")  (validation)   r-package.yml"
    printf "  %-14s %s\n" "CI render"  "$ci_render_label  (validation)   render-report.yml"
    printf "  %-14s %s\n" "unit tests" "$(_zzc_onoff "$tests")  (validation)   inst/tinytest/"
    printf "  %-14s %s\n" "code quality" "$(_zzc_onoff "$quality")  (validation)   .pre-commit-config.yaml"
    printf "  %-14s %s\n" "data hash"  "$(_zzc_onoff "$data")  (capture)      data-manifest.sha256"
    printf "  %-14s %s\n" "cloud"      "devcontainer $(_zzc_onoff "$dev")  workspace $(_zzc_onoff "$workspace")  binder $(_zzc_onoff "$binder")"
    printf "  %-14s %s\n" "git"        "$(_zzc_onoff "$git_on")"
    echo ""
    echo "Levels: L0 locatable, L1 pinned packages, L2 pinned environment, L3 verified."
    if [[ -n "$verified" ]]; then
        echo "verified: $verified  (zzc verify --full)"
    elif [[ -n "$verified_stale" ]]; then
        echo "verified: no  ($verified_stale)"
    else
        echo "verified: no  (run 'zzc verify' for coherence, 'zzc verify --full' for L3)"
    fi
    echo ""
}
