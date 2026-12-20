#!/bin/bash
##############################################################################
# ZZCOLLAB INIT DEFAULTS TESTS
##############################################################################
#
# Regression tests for two init-time defaults:
#   - the pdf capability recorded in .zzcollab-state at init must follow the
#     archetype (manuscript and book need PDF), so a later 'zzc docker' emits
#     the TeX Live block on a base without TeX;
#   - with no profile configured anywhere, every path that resolves a base
#     image uses ZZCOLLAB_DEFAULT_BASE_IMAGE (init followed by docker, as the
#     feature wizard does, and a standalone 'zzc docker').
#
# Run individually:
#   bash tests/shell/test-init-defaults.sh
##############################################################################

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test_helpers.sh"

# User config with identity but no profile, and a docker stub that fails
# every call, so digest resolution falls back to an unpinned FROM line
# (ZZCOLLAB_ALLOW_UNPINNED) without network or a daemon.
_seed_no_profile_config() {
    mkdir -p cfg proj bin
    cat > cfg/config.yaml << 'EOF'
author:
  name: "Init Tester"
  email: "init@example.com"
defaults:
  r_version: "4.6.0"
license:
  type: "GPL-3"
EOF
    printf '#!/bin/bash\nexit 1\n' > bin/docker
    chmod +x bin/docker
    export ZZCOLLAB_CONFIG_USER="$PWD/cfg/config.yaml"
    export ZZCOLLAB_CONFIG_USER_DIR="$PWD/cfg"
    export ZZCOLLAB_ALLOW_UNPINNED=true
    export ZZCOLLAB_NO_BUILD=true
    export PATH="$PWD/bin:$PATH"
}

_init_project() {
    ZZCOLLAB_ACCEPT_DEFAULTS=true \
        bash "$ZZCOLLAB_ROOT/zzcollab.sh" init --force --archetype "$1" \
        < /dev/null > /dev/null 2>&1 || true
}

_state_pdf() {
    grep -m1 '^pdf=' .zzcollab-state 2>/dev/null | cut -d= -f2-
}

test_init_records_pdf_from_archetype() {
    setup_test
    _seed_no_profile_config
    local a expected
    for a in manuscript book analysis; do
        mkdir -p "p-$a"
        (
            cd "p-$a"
            _init_project "$a"
            expected=false
            [[ "$a" == "manuscript" || "$a" == "book" ]] && expected=true
            assert_equals "$expected" "$(_state_pdf)" \
                "init --archetype $a records pdf=$expected"
        )
    done
    teardown_test
}

test_manuscript_dockerfile_gets_texlive() {
    setup_test
    _seed_no_profile_config
    cd proj
    _init_project manuscript
    bash "$ZZCOLLAB_ROOT/zzcollab.sh" -y --no-build docker --profile tidyverse \
        < /dev/null > /dev/null 2>&1 || true
    assert_true "[[ -f Dockerfile ]]" "zzc docker wrote a Dockerfile"
    assert_true "grep -q 'install_texlive.sh' Dockerfile" \
        "manuscript on rocker/tidyverse gets the TeX Live block"
    teardown_test
}

test_standalone_docker_uses_default_base() {
    setup_test
    _seed_no_profile_config
    cd proj
    _init_project analysis
    bash "$ZZCOLLAB_ROOT/zzcollab.sh" -y --no-build docker \
        < /dev/null > /dev/null 2>&1 || true
    assert_true "grep -q '^FROM rocker/tidyverse:' Dockerfile" \
        "standalone zzc docker with no profile uses the default base"
    teardown_test
}

# The feature wizard calls cmd_docker in the same shell as cmd_init, after
# init_export_config_vars has exported BASE_IMAGE. Reproduce that sequence.
test_init_then_docker_uses_default_base() {
    setup_test
    _seed_no_profile_config
    cd proj
    _init_project analysis
    (
        set +eu
        # shellcheck source=/dev/null
        source "$ZZCOLLAB_ROOT/zzcollab.sh"
        load_config > /dev/null 2>&1
        init_export_config_vars > /dev/null 2>&1
        cmd_docker > /dev/null 2>&1
    ) < /dev/null || true
    assert_true "grep -q '^FROM rocker/tidyverse:' Dockerfile" \
        "init followed by docker with no profile uses the default base"
    teardown_test
}

# The analysis type does not install TeX, so its starter must not declare a
# pdf format that the image cannot render.
test_analysis_starter_is_html_only() {
    setup_test
    _seed_no_profile_config
    cd proj
    _init_project analysis
    assert_true "[[ -f analysis/report/index.qmd ]]" "analysis starter exists"
    assert_true "grep -q '^  html:' analysis/report/index.qmd" \
        "analysis starter declares an html format"
    assert_false "grep -q '^  pdf:' analysis/report/index.qmd" \
        "analysis starter declares no pdf format"
    teardown_test
}

# A config override of pdf must be recorded in the state, not the value the
# state held before.
test_state_records_config_pdf_override() {
    setup_test
    _seed_no_profile_config
    cd proj
    _init_project analysis
    assert_equals "false" "$(_state_pdf)" "analysis starts with pdf=false"
    bash "$ZZCOLLAB_ROOT/zzcollab.sh" config set-local pdf true \
        < /dev/null > /dev/null 2>&1 || true
    bash "$ZZCOLLAB_ROOT/zzcollab.sh" -y --no-build docker --profile tidyverse \
        < /dev/null > /dev/null 2>&1 || true
    assert_equals "true" "$(_state_pdf)" \
        "regeneration records the config pdf=true"
    teardown_test
}

# A non-rocker base gets a layout-neutral Dockerfile: the site profile and
# library are located through R, and packages come from the source snapshot
# rather than rocker-Ubuntu binaries.
test_non_rocker_dockerfile_is_layout_neutral() {
    setup_test
    _seed_no_profile_config
    cd proj
    _init_project analysis
    bash "$ZZCOLLAB_ROOT/zzcollab.sh" -y --no-build docker --base-image r-base \
        < /dev/null > /dev/null 2>&1 || true
    assert_true "grep -q '^FROM r-base:' Dockerfile" "FROM uses r-base"
    assert_false "grep -v '^#' Dockerfile | grep -q '/usr/local/lib/R'" \
        "no rocker R paths remain outside comments"
    assert_true "grep -q 'R RHOME' Dockerfile" "site profile located via R RHOME"
    assert_false "grep -q 'cran/__linux__/' Dockerfile" \
        "no rocker-Ubuntu binary repository for a non-rocker base"
    assert_true "grep -q 'RENV_CONFIG_PPM_ENABLED=FALSE' Dockerfile" \
        "renv does not rewrite the source URL into a binary URL"
    assert_true "grep -q 'libuv1-dev' Dockerfile" \
        "build headers for the source-built dev tooling"
    teardown_test
}

##############################################################################
# RUN ALL TESTS
##############################################################################

run_test_suite
