#!/bin/bash
##############################################################################
# ZZCOLLAB DOCKER MODULE TESTS
##############################################################################
# Tests for modules/docker.sh - Docker containerization
# Tests pure functions that don't require Docker runtime.
##############################################################################

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test_helpers.sh"

load_module_for_testing "core.sh"
load_module_for_testing "docker.sh"

##############################################################################
# TEST: is_rocker_base_image (advisory only; capability is probed at build)
##############################################################################

test_is_rocker_base_image() {
  assert_true "is_rocker_base_image rocker/tidyverse:4.6.0" \
    "rocker/tidyverse is a rocker base"
  assert_true "is_rocker_base_image docker.io/rocker/r-ver:4.6.0" \
    "a docker.io-qualified rocker image is a rocker base"
  assert_false "is_rocker_base_image myrepo/custom:latest" \
    "a custom image is not a rocker base"
}

##############################################################################
# TEST: generate_tools_install emits build-time-probed layers
##############################################################################

# Extract a 'RUN <<'NAME'' heredoc body from generated Dockerfile text.
_heredoc_body() {
  printf '%s\n' "$1" | sed -n "/^RUN <<'$2'\$/,/^$2\$/p" | sed '1d;$d'
}

# Extract the pandoc RUN command, without the RUN keyword.
_pandoc_run() {
  printf '%s\n' "$1" |
    sed -n '/^RUN if ! command -v pandoc/,/^    fi$/p' | sed '1s/^RUN //'
}

# A PATH holding only logging stubs, so a guard body can run on the host
# without touching it. Every stubbed command appends its name to calls.log.
_stub_path() {
  local dir="$1" cmd
  mkdir -p "$dir"
  shift
  for cmd in "$@"; do
    printf '#!/bin/sh\necho %s >> "%s/calls.log"\n' "$cmd" "$dir" > "$dir/$cmd"
    chmod +x "$dir/$cmd"
  done
}

test_tools_install_pandoc_layer_on_every_base() {
  local base out
  for base in rocker/r-ver:4.6.0 rocker/tidyverse:4.6.0 myrepo/custom:1; do
    out=$(CONFIG_PDF=false generate_tools_install "$base" 2>/dev/null)
    assert_output_contains "$out" "if ! command -v pandoc" \
      "pandoc layer is probed at build time on $base"
  done
}

test_pandoc_guard_skips_when_present_and_installs_when_absent() {
  setup_test
  local out body
  out=$(CONFIG_PDF=false generate_tools_install "rocker/r-ver:4.6.0" 2>/dev/null)
  body=$(_pandoc_run "$out")
  assert_output_contains "$body" "apt-get install" "extracted the pandoc RUN"

  _stub_path "$TEST_TEMP_DIR/has" apt-get rm pandoc
  PATH="$TEST_TEMP_DIR/has" /bin/sh -c "$body"
  assert_false "[[ -s $TEST_TEMP_DIR/has/calls.log ]]" \
    "pandoc present: no apt-get call"

  _stub_path "$TEST_TEMP_DIR/lacks" apt-get rm
  PATH="$TEST_TEMP_DIR/lacks" /bin/sh -c "$body"
  assert_true "grep -q apt-get $TEST_TEMP_DIR/lacks/calls.log" \
    "pandoc absent: apt-get installs it"
  teardown_test
}

test_tools_install_no_tex_without_pdf() {
  local out
  out=$(CONFIG_PDF=false CONFIG_ARCHETYPE=analysis \
    generate_tools_install "rocker/tidyverse:4.6.0" 2>/dev/null)
  if printf '%s\n' "$out" | grep -q -e TEXCHECK -e install_texlive; then
    echo "FAIL: a project without pdf must not get TeX layers" >&2
    return 1
  fi
}

# verse is no longer special-cased by name: the install layer is emitted
# and exits early inside the image when tlmgr is already present.
test_tools_install_pdf_layers_on_any_base() {
  local base out
  for base in rocker/tidyverse:4.6.0 rocker/verse:4.6.0; do
    out=$(CONFIG_PDF=true generate_tools_install "$base" 2>/dev/null)
    assert_output_contains "$out" "RUN <<'TEXCHECK'" \
      "pdf on $base emits the rocker check"
    assert_output_contains "$out" "/rocker_scripts/install_texlive.sh" \
      "pdf on $base emits the guarded TeX install"
    assert_output_contains "$out" "if [(]!requireNamespace[(]p, quietly = TRUE[)][)]" \
      "pdf on $base installs curl and bookdown only when missing"
  done
}

test_tools_install_rocker_check_precedes_tool_layers() {
  local out check_line pandoc_line
  out=$(CONFIG_PDF=true generate_tools_install "rocker/tidyverse:4.6.0" 2>/dev/null)
  check_line=$(printf '%s\n' "$out" | grep -n "RUN <<'TEXCHECK'" | cut -d: -f1)
  pandoc_line=$(printf '%s\n' "$out" | grep -n "command -v pandoc" | head -1 | cut -d: -f1)
  assert_true "[[ -n '$check_line' && -n '$pandoc_line' ]]" \
    "both the rocker check and the pandoc layer are emitted"
  assert_true "[[ $check_line -lt $pandoc_line ]]" \
    "the rocker check runs before the pandoc layer"
}

test_texcheck_guard_behavior() {
  setup_test
  if [[ -e /usr/local/texlive/bin/linux/tlmgr || -e /rocker_scripts/install_texlive.sh ]]; then
    echo "  SKIP: host has a TeX Live or rocker tree at the probed paths"
    teardown_test
    return 0
  fi
  local out body rc
  out=$(CONFIG_PDF=true generate_tools_install "myrepo/custom:1" 2>/dev/null)
  body=$(_heredoc_body "$out" TEXCHECK)

  _stub_path "$TEST_TEMP_DIR/none"
  rc=0
  PATH="$TEST_TEMP_DIR/none" /bin/sh -c "$body" 2>"$TEST_TEMP_DIR/err" || rc=$?
  assert_equals "1" "$rc" "no TeX and no rocker script: the build fails"
  assert_true "grep -q 'requires a rocker base image' $TEST_TEMP_DIR/err" \
    "the failure names the rocker requirement"

  # tlmgr on PATH outside rocker's layout is not accepted.
  _stub_path "$TEST_TEMP_DIR/tex" tlmgr
  rc=0
  PATH="$TEST_TEMP_DIR/tex" /bin/sh -c "$body" 2>/dev/null || rc=$?
  assert_equals "1" "$rc" "tlmgr outside /usr/local/texlive is rejected"

  # A rocker TeX tree passes. Point the probe at a fake tree, since the
  # real path cannot be created without root.
  mkdir -p "$TEST_TEMP_DIR/texlive/bin/linux"
  _stub_path "$TEST_TEMP_DIR/texlive/bin/linux" tlmgr
  rc=0
  PATH="$TEST_TEMP_DIR/none" /bin/sh -c \
    "${body//\/usr\/local\/texlive/$TEST_TEMP_DIR/texlive}" || rc=$?
  assert_equals "0" "$rc" "a base with rocker's TeX tree passes the check"
  teardown_test
}

test_texlive_install_skips_when_tlmgr_present() {
  setup_test
  local out body rc
  out=$(CONFIG_PDF=true generate_tools_install "rocker/verse:4.6.0" 2>/dev/null)
  body=$(_heredoc_body "$out" TEXLIVE)
  assert_output_contains "$body" "install_texlive.sh" \
    "extracted the TeX install layer emitted for verse"
  mkdir -p "$TEST_TEMP_DIR/texlive/bin/linux"
  _stub_path "$TEST_TEMP_DIR/texlive/bin/linux" tlmgr
  _stub_path "$TEST_TEMP_DIR/tools" apt-get wget
  rc=0
  PATH="$TEST_TEMP_DIR/tools" /bin/sh -c \
    "${body//\/usr\/local\/texlive/$TEST_TEMP_DIR/texlive}" \
    > "$TEST_TEMP_DIR/out" || rc=$?
  assert_equals "0" "$rc" "TeX install layer exits cleanly when TeX is present"
  assert_false "[[ -s $TEST_TEMP_DIR/tools/calls.log ]]" \
    "no apt-get or wget call when TeX is present"
  teardown_test
}

test_tools_install_pdf_utilities_layer() {
  local out
  out=$(CONFIG_PDF=true CONFIG_ARCHETYPE=manuscript \
    generate_tools_install "rocker/tidyverse:4.6.0" 2>/dev/null)
  assert_output_contains "$out" "command -v qpdf" "pdf project probes qpdf"
  assert_output_contains "$out" "command -v gs" "pdf project probes ghostscript"
  out=$(CONFIG_PDF=false CONFIG_ARCHETYPE=package \
    generate_tools_install "rocker/tidyverse:4.6.0" 2>/dev/null)
  assert_output_contains "$out" "command -v qpdf" "package type probes qpdf"
  if printf '%s\n' "$out" | grep -q "command -v gs"; then
    echo "FAIL: package type should not install ghostscript" >&2
    return 1
  fi
  out=$(CONFIG_PDF=false CONFIG_ARCHETYPE=simulation \
    generate_tools_install "rocker/tidyverse:4.6.0" 2>/dev/null)
  if printf '%s\n' "$out" | grep -q "command -v qpdf"; then
    echo "FAIL: simulation type should not install qpdf" >&2
    return 1
  fi
}

test_pdf_utilities_guard_behavior() {
  setup_test
  local out body
  out=$(CONFIG_PDF=true CONFIG_ARCHETYPE=manuscript \
    generate_tools_install "rocker/tidyverse:4.6.0" 2>/dev/null)
  body=$(printf '%s\n' "$out" |
    sed -n "/^RUN pkgs=''/,/^    fi$/p" | sed '1s/^RUN //')
  assert_output_contains "$body" "apt-get install" "extracted the utilities RUN"
  _stub_path "$TEST_TEMP_DIR/has" apt-get rm qpdf gs
  PATH="$TEST_TEMP_DIR/has" /bin/sh -c "$body"
  assert_false "[[ -s $TEST_TEMP_DIR/has/calls.log ]]" \
    "both present: no apt-get call"
  _stub_path "$TEST_TEMP_DIR/lacks" apt-get rm qpdf
  PATH="$TEST_TEMP_DIR/lacks" /bin/sh -c "$body"
  assert_true "grep -q apt-get $TEST_TEMP_DIR/lacks/calls.log" \
    "ghostscript absent: apt-get installs it"
  teardown_test
}

test_tools_install_analysis_gets_quarto_layer() {
  local out
  out=$(CONFIG_PDF=false CONFIG_ARCHETYPE=analysis \
    generate_tools_install "rocker/r-ver:4.6.0" 2>/dev/null)
  assert_output_contains "$out" "if ! command -v quarto" \
    "analysis renders a Quarto starter, so it gets the Quarto layer"
}

test_tools_install_build_headers_only_off_rocker() {
  local out
  out=$(CONFIG_PDF=false generate_tools_install "r-base" 2>/dev/null)
  assert_output_contains "$out" "libuv1-dev" "non-rocker base gets build headers"
  out=$(CONFIG_PDF=false generate_tools_install "rocker/r-ver:4.6.0" 2>/dev/null)
  if printf '%s\n' "$out" | grep -q "libuv1-dev"; then
    echo "FAIL: rocker bases use binaries and need no build headers" >&2
    return 1
  fi
}

test_tools_install_quarto_layer_is_probed() {
  local out
  out=$(CONFIG_PDF=false CONFIG_ARCHETYPE=blog \
    generate_tools_install "rocker/tidyverse:4.6.0" 2>/dev/null)
  assert_output_contains "$out" "if ! command -v quarto" \
    "blog gets a build-time-probed Quarto layer, whatever the base name"
}

test_tools_install_always_has_languageserver() {
  local result
  result=$(generate_tools_install "rocker/r-ver:4.4.0")
  assert_output_contains "$result" "languageserver" \
    "should always install languageserver"
}

test_tools_install_excludes_project_packages() {
  # Project packages such as yaml and here are dependencies declared in
  # DESCRIPTION and restored from renv.lock; the tools layer must not
  # install them outside the lockfile (see generate_tools_install).
  local result
  result=$(generate_tools_install "rocker/r-ver:4.4.0")
  assert_false "grep -q \"'yaml'\" <<< \"\$result\"" \
    "tools install must not install the project package yaml"
}

test_tools_install_analysis_no_tinytex() {
  local result
  result=$(generate_tools_install "rocker/r-ver:4.4.0" "analysis")
  if echo "$result" | grep -q "tinytex"; then
    echo "FAIL: analysis profile should not install tinytex" >&2
    return 1
  fi
}

##############################################################################
# TEST: extract_r_version (with mocked renv.lock)
##############################################################################

test_extract_r_version_from_renv_lock() {
  setup_test
  cat > "$TEST_TEMP_DIR/renv.lock" << 'EOF'
{
  "R": {
    "Version": "4.4.1",
    "Repositories": [
      {
        "Name": "CRAN",
        "URL": "https://cran.rstudio.com"
      }
    ]
  }
}
EOF
  cd "$TEST_TEMP_DIR"
  local result
  result=$(extract_r_version 2>/dev/null)
  assert_equals "4.4.1" "$result" \
    "Should extract R version from renv.lock"
  teardown_test
}

test_extract_r_version_from_env_var() {
  setup_test
  export R_VERSION="4.3.2"
  local result
  result=$(extract_r_version 2>/dev/null)
  assert_equals "4.3.2" "$result" \
    "Should use R_VERSION env var when set"
  unset R_VERSION
  teardown_test
}

test_extract_r_version_no_renv_lock_fails() {
  setup_test
  cd "$TEST_TEMP_DIR"
  export ZZCOLLAB_ACCEPT_DEFAULTS=false
  if extract_r_version 2>/dev/null </dev/null; then
    echo "FAIL: Should fail when no renv.lock and no R_VERSION" >&2
    teardown_test
    return 1
  fi
  teardown_test
  return 0
}

##############################################################################
# TEST: compute_dockerfile_hash
##############################################################################

test_compute_dockerfile_hash_consistent() {
  setup_test
  cat > "$TEST_TEMP_DIR/Dockerfile" << 'EOF'
FROM rocker/r-ver:4.4.0
RUN echo "test"
EOF
  cd "$TEST_TEMP_DIR"
  local hash1 hash2
  hash1=$(compute_dockerfile_hash)
  hash2=$(compute_dockerfile_hash)
  assert_equals "$hash1" "$hash2" \
    "Same Dockerfile should produce same hash"
  teardown_test
}

test_compute_dockerfile_hash_changes() {
  setup_test
  cat > "$TEST_TEMP_DIR/Dockerfile" << 'EOF'
FROM rocker/r-ver:4.4.0
RUN echo "version1"
EOF
  cd "$TEST_TEMP_DIR"
  local hash1
  hash1=$(compute_dockerfile_hash)

  cat > "$TEST_TEMP_DIR/Dockerfile" << 'EOF'
FROM rocker/r-ver:4.4.0
RUN echo "version2"
EOF
  local hash2
  hash2=$(compute_dockerfile_hash)

  if [[ "$hash1" == "$hash2" ]]; then
    echo "FAIL: Different Dockerfiles should have different hashes" >&2
    teardown_test
    return 1
  fi
  teardown_test
}

##############################################################################
# TEST: find_cached_image (set -e safety on a cache miss)
##############################################################################

# Regression: a cache MISS must return 0, not 1. When it returned 1, the
# caller `cached_image=$(find_cached_image ...)` tripped set -e and aborted the
# build silently before it started (every first build of a project). docker is
# mocked so these tests do not depend on the host daemon or its image cache.

test_find_cached_image_miss_returns_success() {
  docker() { return 0; }  # `docker images ... | head -1` prints nothing
  local out rc
  out=$(find_cached_image "deadbeef") && rc=0 || rc=$?
  unset -f docker
  assert_equals "0" "$rc" \
    "cache miss must return 0 so the caller's set -e does not abort the build"
  if [[ -n "$out" ]]; then
    echo "FAIL: cache miss should produce empty output, got: $out" >&2
    return 1
  fi
}

test_find_cached_image_hit_echoes_id() {
  docker() { echo "sha256:abc123"; }
  local out rc
  out=$(find_cached_image "deadbeef") && rc=0 || rc=$?
  unset -f docker
  assert_equals "0" "$rc" "cache hit must return 0"
  assert_equals "sha256:abc123" "$out" "cache hit must echo the image id"
}

test_find_cached_image_empty_hash_returns_failure() {
  local rc
  find_cached_image "" && rc=0 || rc=$?
  assert_equals "1" "$rc" \
    "empty hash is an invalid lookup and must return 1"
}

##############################################################################
# TEST: image cache keyed by target platform
##############################################################################

# Regression: an amd64 image and an arm64 image built from the same
# Dockerfile and renv.lock shared one cache key, so after a platform
# change 'zzc rebuild' retagged the wrong-architecture image and reported
# success, and 'make r' (--platform linux/arm64) then failed to find it.

test_compute_dockerfile_hash_differs_by_platform() {
  setup_test
  cd "$TEST_TEMP_DIR"
  printf 'FROM rocker/tidyverse:4.4.0\n' > Dockerfile
  printf '{"R": {"Version": "4.4.0"}, "Packages": {}}\n' > renv.lock
  local h_arm h_amd
  h_arm=$(compute_dockerfile_hash "linux/arm64")
  h_amd=$(compute_dockerfile_hash "linux/amd64")
  teardown_test
  if [[ -z "$h_arm" || "$h_arm" == "$h_amd" ]]; then
    echo "FAIL: arm64 and amd64 must hash differently ($h_arm vs $h_amd)" >&2
    return 1
  fi
}

test_compute_dockerfile_hash_platform_stable() {
  setup_test
  cd "$TEST_TEMP_DIR"
  printf 'FROM rocker/tidyverse:4.4.0\n' > Dockerfile
  local h1 h2
  h1=$(compute_dockerfile_hash "linux/arm64")
  h2=$(compute_dockerfile_hash "linux/arm64")
  teardown_test
  assert_equals "$h1" "$h2" \
    "Same content and platform must give the same hash (Dockerfile only)"
}

test_find_cached_image_rejects_wrong_arch() {
  docker() {
    case "$1" in
      images) echo "sha256:amd" ;;
      image)  echo "linux/amd64" ;;
    esac
  }
  local out rc
  out=$(find_cached_image "deadbeef" "linux/arm64") && rc=0 || rc=$?
  unset -f docker
  assert_equals "0" "$rc" "architecture mismatch is a miss, not an error"
  assert_equals "" "$out" "an amd64 image must not satisfy an arm64 lookup"
}

test_find_cached_image_picks_matching_arch() {
  docker() {
    case "$1" in
      images) printf 'sha256:amd\nsha256:arm\n' ;;
      image)
        if [[ "${*: -1}" == "sha256:arm" ]]; then
          echo "linux/arm64"
        else
          echo "linux/amd64"
        fi
        ;;
    esac
  }
  local out
  out=$(find_cached_image "deadbeef" "linux/arm64")
  unset -f docker
  assert_equals "sha256:arm" "$out" \
    "with several labeled images, the one matching the platform is chosen"
}

test_build_platform_arm64_mac() {
  uname() { echo arm64; }
  local p_tidy p_verse
  p_tidy=$(BASE_IMAGE=rocker/tidyverse _build_platform)
  p_verse=$(BASE_IMAGE=rocker/verse _build_platform)
  unset -f uname
  assert_equals "linux/arm64" "$p_tidy" "arm64 host builds multi-arch bases natively"
  assert_equals "linux/amd64" "$p_verse" "verse is amd64-only, so it builds for amd64"
}

test_build_platform_honors_explicit_platform() {
  uname() { echo arm64; }
  local p
  p=$(ZZCOLLAB_PLATFORM=linux/amd64 BASE_IMAGE=rocker/tidyverse _build_platform)
  unset -f uname
  assert_equals "linux/amd64" "$p" \
    "ZZCOLLAB_PLATFORM overrides the arm64 host default (and the cache key)"
}

# Run build_docker_image with docker and uname stubbed; echo the recorded
# build arguments (or BUILD_REFUSED when it returns nonzero), then the log.
_stubbed_build() {
  local host="$1" base="$2" req="${3:-}"
  setup_test
  printf 'FROM %s:4.5.0\n' "$base" > Dockerfile
  printf '{"R":{"Version":"4.5.0"},"Packages":{}}\n' > renv.lock
  local rec="$TEST_TEMP_DIR/args.txt"
  : > "$rec"
  uname() { echo "$host"; }
  docker() {
    case "$1" in
      build) shift; printf '%s\n' "$*" >> "$rec" ;;
    esac
    return 0
  }
  local rc=0 out
  # VERBOSITY_LEVEL=1 is the user's default level, at which warnings show.
  out=$(VERBOSITY_LEVEL=1 CONFIG_DOCKER_RUNTIME=docker BASE_IMAGE="$base" ZZCOLLAB_PLATFORM="$req" \
        build_docker_image testimg false true 2>&1) || rc=$?
  unset -f uname docker
  [[ "$rc" -ne 0 ]] && echo BUILD_REFUSED
  cat "$rec"
  echo "$out"
  teardown_test
}

test_build_passes_explicit_platform() {
  local out
  out=$(_stubbed_build arm64 rocker/tidyverse linux/amd64)
  assert_true "grep -q -- '--platform linux/amd64' <<< \"\$out\"" \
    "PLATFORM=linux/amd64 on an arm64 Mac builds amd64"
  assert_false "grep -q 'BUILD_REFUSED' <<< \"\$out\"" "the build ran"
  assert_false "grep -q 'CI builds linux/amd64' <<< \"\$out\"" \
    "no arm64 warning for an amd64 build"

  out=$(_stubbed_build x86_64 rocker/tidyverse linux/arm64)
  assert_true "grep -q -- '--platform linux/arm64' <<< \"\$out\"" \
    "an explicit platform is passed on an x86_64 host too"
}

test_build_native_arm64_warns() {
  local out
  out=$(_stubbed_build arm64 rocker/tidyverse)
  assert_true "grep -q -- '--platform linux/arm64' <<< \"\$out\"" \
    "default on an arm64 Mac is a native arm64 build"
  assert_true "grep -q 'CI builds linux/amd64' <<< \"\$out\"" \
    "a native arm64 build warns that CI builds amd64"
  assert_true "grep -q 'PLATFORM=linux/amd64' <<< \"\$out\"" \
    "the warning names the CI-matching command"
}

test_build_refuses_verse_arm64() {
  local out
  out=$(_stubbed_build arm64 rocker/verse linux/arm64)
  assert_true "grep -q 'BUILD_REFUSED' <<< \"\$out\"" \
    "verse cannot be built for arm64"
  assert_false "grep -q -- '--platform' <<< \"\$out\"" "no build was attempted"
}

# Run generate_dockerfile in a fresh shell with docker stubbed so the pull
# fails; $1 is the ZZCOLLAB_ALLOW_UNPINNED value. Echoes the return code
# line, then the Dockerfile (if any).
_generate_with_failed_pull() {
  bash -c '
    source "$ZZCOLLAB_LIB_DIR/constants.sh"
    source "$ZZCOLLAB_LIB_DIR/core.sh"
    for m in config.sh status.sh docker.sh; do source "$ZZCOLLAB_MODULES_DIR/$m"; done
    docker() { [[ "$1" == pull ]] && return 1; return 0; }
    export VERBOSITY_LEVEL=0 BASE_IMAGE=rocker/r-ver R_VERSION=4.5.0 ZZCOLLAB_NO_BUILD=true
    rc=0
    ZZCOLLAB_ALLOW_UNPINNED="$1" generate_dockerfile >/dev/null 2>&1 || rc=$?
    echo "rc=$rc"
    cat Dockerfile 2>/dev/null || true
  ' _ "$1"
}

test_unresolved_digest_refuses_unpinned_from() {
  setup_test
  printf '{"R":{"Version":"4.5.0"},"Packages":{}}\n' > renv.lock
  printf 'Package: genfx\nVersion: 0.1.0\n' > DESCRIPTION
  local out
  out=$(_generate_with_failed_pull false)
  assert_true "grep -q '^rc=1' <<< \"\$out\"" \
    "a failed digest resolution stops generation"
  assert_false "[[ -f Dockerfile ]]" "no Dockerfile is written"

  out=$(_generate_with_failed_pull true)
  assert_true "grep -q '^rc=0' <<< \"\$out\"" "--allow-unpinned proceeds"
  assert_true "grep -q '^FROM rocker/r-ver:4.5.0$' <<< \"\$out\"" \
    "the opt-in writes a tag-only FROM"
  teardown_test
}

# Digest resolution uses the configured runtime: podman, not docker.
test_digest_resolution_uses_configured_runtime() {
  local out calls
  calls=$(mktemp)
  out=$(CALLS="$calls" bash -c '
    source "$ZZCOLLAB_LIB_DIR/constants.sh"
    source "$ZZCOLLAB_LIB_DIR/core.sh"
    for m in config.sh docker.sh; do source "$ZZCOLLAB_MODULES_DIR/$m"; done
    command() { [[ "$1 $2" == "-v podman" ]] && return 0; builtin command "$@"; }
    podman() {
      case "$1" in
        pull) echo "podman $*" >> "$CALLS"; return 0 ;;
        inspect) echo "docker.io/rocker/r-ver@sha256:feed"; return 0 ;;
      esac
    }
    docker() { echo "docker $*" >> "$CALLS"; return 1; }
    CONFIG_DOCKER_RUNTIME=podman resolve_image_digest rocker/r-ver:4.5.0
  ' 2>&1)
  assert_true "grep -q '^sha256:feed$' <<< \"\$out\"" \
    "podman's digest is returned"
  assert_true "grep -q '^podman pull --platform linux/amd64' '$calls'" \
    "the pull goes through podman"
  assert_false "grep -q '^docker' '$calls'" "docker is not used"
  rm -f "$calls"
}

# generate_dockerfile wires the probe in: the image is pulled first, probed
# without pulling again, and its own codename (jammy here, not the noble the
# R version maps to) chooses the binary repository. $1 is the reply of the
# stubbed probe ('jammy', '' for a plain image, or 'fail' for no image).
_generate_with_probe() {
  CALLS="$2" PROBE="$1" bash -c '
    source "$ZZCOLLAB_LIB_DIR/constants.sh"
    source "$ZZCOLLAB_LIB_DIR/core.sh"
    for m in config.sh status.sh docker.sh; do source "$ZZCOLLAB_MODULES_DIR/$m"; done
    docker() {
      echo "docker $*" >> "$CALLS"
      case "$1" in
        pull) return 0 ;;
        inspect) echo "docker.io/myorg/r-team@sha256:feed"; return 0 ;;
        run) [[ "$PROBE" == fail ]] && return 125; [[ -n "$PROBE" ]] && echo "$PROBE"; return 0 ;;
      esac
    }
    export VERBOSITY_LEVEL=0 BASE_IMAGE=myorg/r-team R_VERSION=4.6.0 ZZCOLLAB_NO_BUILD=true
    generate_dockerfile > /dev/null 2>&1 || echo "rc=$?"
    cat Dockerfile 2> /dev/null || true
  '
}

test_generate_dockerfile_probes_rocker_derived_base() {
  setup_test
  printf '{"R":{"Version":"4.6.0"},"Packages":{}}\n' > renv.lock
  printf 'Package: genfx\nVersion: 0.1.0\n' > DESCRIPTION
  local out calls
  calls="$TEST_TEMP_DIR/calls.log"

  out=$(_generate_with_probe jammy "$calls")
  assert_true "grep -q 'cran/__linux__/jammy/' <<< \"\$out\"" \
    "the probed codename, not the R-version map, picks the binaries"
  assert_false "grep -q 'libuv1-dev' <<< \"\$out\"" \
    "no build headers for a rocker-derived base"
  assert_true "grep -q '^docker run .*--pull=never.* myorg/r-team:4.6.0' '$calls'" \
    "the probe runs the pulled image without pulling again"
  assert_true "awk '/^docker pull/{p=NR} /^docker run/{r=NR} END{exit !(p && r && p < r)}' '$calls'" \
    "the image is pulled before it is probed"

  rm -f "$calls" Dockerfile
  out=$(_generate_with_probe "" "$calls")
  assert_true "grep -q 'RENV_CONFIG_PPM_ENABLED=FALSE' <<< \"\$out\"" \
    "an image without /rocker_scripts builds from source"

  rm -f "$calls" Dockerfile
  out=$(_generate_with_probe fail "$calls")
  assert_true "grep -q 'RENV_CONFIG_PPM_ENABLED=FALSE' <<< \"\$out\"" \
    "an image that cannot be probed builds from source"
  assert_equals "2" "$(grep -c '^docker run' "$calls")" \
    "a failed amd64 probe is retried on the native platform"
  teardown_test
}

test_dockerfile_pins_blas_threads() {
  setup_test
  printf '{"R":{"Version":"4.5.0"},"Packages":{}}\n' > renv.lock
  printf 'Package: genfx\nVersion: 0.1.0\n' > DESCRIPTION
  local out v
  out=$(_generate_with_failed_pull true)
  for v in OMP_NUM_THREADS OPENBLAS_NUM_THREADS MKL_NUM_THREADS; do
    assert_true "grep -q '^ *$v=1' <<< \"\$out\"" "generated ENV sets $v=1"
  done
  teardown_test
}

test_build_platform_other_hosts() {
  local p_x86 p_aarch
  uname() { echo x86_64; }
  p_x86=$(BASE_IMAGE=rocker/tidyverse _build_platform)
  uname() { echo aarch64; }
  p_aarch=$(BASE_IMAGE=rocker/tidyverse _build_platform)
  unset -f uname
  assert_equals "linux/amd64" "$p_x86" "x86_64 host builds amd64"
  assert_equals "linux/arm64" "$p_aarch" "Linux aarch64 host builds arm64"
}

##############################################################################
# TEST: Dockerfile generation determinism (T-2)
##############################################################################

# Identical inputs must produce a byte-identical Dockerfile.
test_dockerfile_generation_is_deterministic() {
  setup_test
  cd "$TEST_TEMP_DIR"
  cat > renv.lock << 'EOF'
{
  "R": {"Version": "4.4.0", "Repositories": [{"Name": "CRAN", "URL": "https://cloud.r-project.org"}]},
  "Packages": {}
}
EOF
  PPM_SNAPSHOT=2026-01-01 generate_dockerfile_inline \
    "rocker/tidyverse" "4.4.0" "" "" "" > /dev/null 2>&1
  cp Dockerfile Dockerfile.first
  rm -f Dockerfile
  PPM_SNAPSHOT=2026-01-01 generate_dockerfile_inline \
    "rocker/tidyverse" "4.4.0" "" "" "" > /dev/null 2>&1
  if ! diff -q Dockerfile Dockerfile.first > /dev/null 2>&1; then
    echo "FAIL: Identical inputs produced different Dockerfiles" >&2
    diff Dockerfile Dockerfile.first >&2 || true
    teardown_test
    return 1
  fi
  teardown_test
}

# Hash stability: compute_dockerfile_hash must be stable WITH renv.lock present
# (the original test used an empty directory, exercising only the fallback).
test_compute_dockerfile_hash_stable_with_renv_lock() {
  setup_test
  cd "$TEST_TEMP_DIR"
  cat > Dockerfile << 'EOF'
FROM rocker/tidyverse:4.4.0
EOF
  cat > renv.lock << 'EOF'
{"R": {"Version": "4.4.0"}, "Packages": {}}
EOF
  local h1 h2
  h1=$(compute_dockerfile_hash)
  h2=$(compute_dockerfile_hash)
  assert_equals "$h1" "$h2" \
    "Hash must be stable across repeated calls with renv.lock present"
  teardown_test
}

# Mutating renv.lock must change the hash so stale cache entries are evicted.
test_compute_dockerfile_hash_changes_with_renv_lock_mutation() {
  setup_test
  cd "$TEST_TEMP_DIR"
  cat > Dockerfile << 'EOF'
FROM rocker/tidyverse:4.4.0
EOF
  cat > renv.lock << 'EOF'
{"R": {"Version": "4.4.0"}, "Packages": {}}
EOF
  local h1
  h1=$(compute_dockerfile_hash)
  # Mutate lockfile
  cat > renv.lock << 'EOF'
{"R": {"Version": "4.4.1"}, "Packages": {}}
EOF
  local h2
  h2=$(compute_dockerfile_hash)
  if [[ "$h1" == "$h2" ]]; then
    echo "FAIL: Hash did not change after renv.lock mutation" >&2
    teardown_test
    return 1
  fi
  teardown_test
}

##############################################################################
# TEST: rocker-derived bases (team images built on rocker) get rocker binaries
##############################################################################

# A stub container runtime that prints $1 for any command, standing in for a
# probe of an image's /rocker_scripts and /etc/os-release.
_stub_runtime() {
  local dir="$1" reply="$2"
  mkdir -p "$dir"
  printf '#!/bin/sh\necho "%s"\n' "$reply" > "$dir/docker"
  chmod +x "$dir/docker"
}

test_rocker_base_codename_by_name_and_probe() {
  setup_test
  assert_equals "noble" "$(rocker_base_codename rocker/r-ver 4.6.0)" \
    "a rocker/* name maps from the R version without a probe"
  assert_equals "" \
    "$(CONFIG_DOCKER_RUNTIME=zzc-no-such-runtime rocker_base_codename myorg/r-team 4.6.0)" \
    "no runtime: a non-rocker name is treated as non-rocker"
  _stub_runtime "$TEST_TEMP_DIR/rocker" "jammy"
  assert_equals "jammy" \
    "$(PATH="$TEST_TEMP_DIR/rocker:$PATH" CONFIG_DOCKER_RUNTIME=docker rocker_base_codename myorg/r-team 4.6.0)" \
    "a probed rocker-derived image reports its own Ubuntu codename"
  _stub_runtime "$TEST_TEMP_DIR/plain" ""
  assert_equals "" \
    "$(PATH="$TEST_TEMP_DIR/plain:$PATH" CONFIG_DOCKER_RUNTIME=docker rocker_base_codename library/r-base 4.6.0)" \
    "an image without /rocker_scripts is not rocker-derived"
  teardown_test
}

test_rocker_derived_dockerfile_uses_binaries_and_guard() {
  setup_test
  cd "$TEST_TEMP_DIR"
  ZZCOLLAB_TEMPLATE_VERSION=test PPM_SNAPSHOT=2026-01-01 generate_dockerfile_inline \
    "myorg/r-team" "4.6.0" "" "" "" "" "jammy" > /dev/null 2>&1
  assert_true "grep -q 'cran/__linux__/jammy/2026-01-01' Dockerfile" \
    "a rocker-derived base gets the binary repository for its codename"
  assert_false "grep -q 'RENV_CONFIG_PPM_ENABLED=FALSE' Dockerfile" \
    "a rocker-derived base keeps renv's binary handling"
  assert_true "grep -q '/rocker_scripts' Dockerfile" \
    "a rocker-derived base gets a build-time ancestry guard"
  assert_true "grep -qF \"!= 'jammy'\" Dockerfile" \
    "the guard checks the detected codename"
  teardown_test
}

test_non_rocker_dockerfile_stays_source_without_codename() {
  setup_test
  cd "$TEST_TEMP_DIR"
  ZZCOLLAB_TEMPLATE_VERSION=test PPM_SNAPSHOT=2026-01-01 generate_dockerfile_inline \
    "library/r-base" "4.6.0" "" "" "" "" > /dev/null 2>&1
  assert_true "grep -q 'packagemanager.posit.co/cran/2026-01-01' Dockerfile" \
    "a non-rocker base gets the source snapshot"
  assert_true "grep -q 'RENV_CONFIG_PPM_ENABLED=FALSE' Dockerfile" \
    "a non-rocker base turns off renv's binary rewriting"
  assert_false "grep -q '/rocker_scripts' Dockerfile" \
    "no ancestry guard for a non-rocker base"
  teardown_test
}

test_tools_install_no_headers_for_rocker_derived() {
  local out
  out=$(CONFIG_PDF=false generate_tools_install "myorg/r-team" true 2>/dev/null)
  assert_false "grep -q libuv1-dev <<< \"\$out\"" \
    "a rocker-derived base installs binaries, so needs no build headers"
  out=$(CONFIG_PDF=false generate_tools_install "myorg/r-team" false 2>/dev/null)
  assert_output_contains "$out" "libuv1-dev" \
    "a non-rocker base still gets build headers"
}

##############################################################################
# TEST: get_ubuntu_codename
##############################################################################

# Both sides of each boundary in the rocker/r-ver base images.
CODENAME_CASES="4.2.1:focal 4.2.2:jammy 4.4.1:jammy 4.4.2:noble \
4.6.0:noble 4.6.1:noble 4.6.2:resolute 4.7.0:resolute"

test_ubuntu_codename_follows_rocker_base() {
  local case version expected
  for case in $CODENAME_CASES; do
    version="${case%%:*}"
    expected="${case##*:}"
    assert_equals "$expected" "$(get_ubuntu_codename "$version")" \
      "R $version should map to $expected" || return 1
  done
}

test_ubuntu_codename_unparseable_input_is_noble() {
  assert_equals "noble" "$(get_ubuntu_codename "latest")" \
    "Unparseable input should map to the base of the default R version"
}

# check-binaries.py carries its own copy of the mapping, so the two can drift.
test_check_binaries_agrees_with_ubuntu_codename() {
  local script="$SCRIPT_DIR/../../templates/tools/check-binaries.py"
  local case version expected actual
  for case in $CODENAME_CASES; do
    version="${case%%:*}"
    expected="${case##*:}"
    actual=$(python3 -c '
import runpy, sys
mod = runpy.run_path(sys.argv[1])
print(mod["rocker_os_slug"](sys.argv[2])[0])
' "$script" "$version")
    assert_equals "$expected" "$actual" \
      "check-binaries.py: R $version should map to $expected" || return 1
  done
}

##############################################################################
# RUN ALL TESTS
##############################################################################

run_test_suite
