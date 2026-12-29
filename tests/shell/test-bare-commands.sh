#!/bin/bash
##############################################################################
# ZZCOLLAB BARE COMMAND TESTS
##############################################################################
#
# Project types (zzc manuscript) and base shortcuts (zzc rstudio) are both bare
# commands, sharing one namespace with the subcommands. These tests check that
# the two sets stay disjoint and in step with templates/bundles.yaml and the
# dispatcher, that a bare type command records its type before the Dockerfile
# is generated (so PDF types get the TeX layer), that each takes only its one
# flag, that the removed 'publishing' base fails with directions, and that the
# old spellings (--archetype, --profile, archetype=) still work.
#
# Run individually:
#   bash tests/shell/test-bare-commands.sh
##############################################################################

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/test_helpers.sh"

ZZC="$ZZCOLLAB_ROOT/zzcollab.sh"

# User config with identity and no base, and a docker stub that fails every
# call, so digest resolution falls back to an unpinned FROM line without
# network or a daemon.
_seed() {
    mkdir -p cfg proj bin
    cat > cfg/config.yaml << 'EOF'
author:
  name: "Bare Tester"
  email: "bare@example.com"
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

_zzc() {
    ZZCOLLAB_ACCEPT_DEFAULTS=true bash "$ZZC" -y --no-build "$@" < /dev/null
}

_state() {
    grep -m1 "^$1=" .zzcollab-state 2>/dev/null | cut -d= -f2-
}

_from() {
    grep -m1 '^FROM ' Dockerfile 2>/dev/null | awk '{print $2}'
}

# The labels of a dispatcher case line that follows ANCHOR in zzcollab.sh.
_dispatch_line() {
    awk -v anchor="$1" '
        index($0, anchor) { found = 1; next }
        found && /^[[:space:]]+[a-z|]+\)[[:space:]]*$/ {
            gsub(/[[:space:])]/, ""); gsub(/\|/, " "); print; exit
        }' "$ZZC"
}

_sorted() { tr ' ' '\n' | grep -v '^$' | sort | tr '\n' ' '; }

##############################################################################
# NAMESPACE
##############################################################################

test_type_and_base_sets_match_dispatcher_and_bundles() {
    local types bases yaml_bases
    types=$(bash -c "source '$ZZCOLLAB_ROOT/lib/core.sh' >/dev/null 2>&1; echo \"\$ZZCOLLAB_PROJECT_TYPES\"")
    bases=$(bash -c "source '$ZZCOLLAB_ROOT/lib/core.sh' >/dev/null 2>&1; echo \"\$ZZCOLLAB_BASE_SHORTCUTS\"")
    assert_not_empty "$types" "ZZCOLLAB_PROJECT_TYPES is defined"
    assert_not_empty "$bases" "ZZCOLLAB_BASE_SHORTCUTS is defined"
    assert_equals "$(_sorted <<< "$types")" \
        "$(_dispatch_line 'Project types as standalone commands' | _sorted)" \
        "type list matches the type dispatcher"
    assert_equals "$(_sorted <<< "$bases")" \
        "$(_dispatch_line 'Profile names as standalone commands' | _sorted)" \
        "base list matches the base dispatcher"
    yaml_bases=$(awk '
        /^profiles:/ { p = 1; next }
        p && /^[^ #]/ { p = 0 }
        p && /^  [A-Za-z0-9_-]+:[ ]*$/ { sub(/^  /, ""); sub(/:.*/, ""); print }
        ' "$ZZCOLLAB_ROOT/templates/bundles.yaml" | tr '\n' ' ')
    assert_equals "$(_sorted <<< "$bases")" "$(_sorted <<< "$yaml_bases")" \
        "base list matches the profiles in bundles.yaml"
}

test_bare_names_do_not_collide_with_subcommands() {
    local labels name clash=""
    # Every other label of main()'s top-level dispatcher.
    labels=$(awk '/^main\(\)/ { m = 1 } m && /^            [a-z][a-z|-]*\)/ {
                 sub(/^ +/, ""); sub(/\).*/, ""); gsub(/\|/, " "); print }' "$ZZC")
    labels=$(tr ' ' '\n' <<< "$labels" | grep -v '^$')
    for name in analysis manuscript book package simulation blog minimal tidyverse rstudio; do
        [[ $(grep -cx "$name" <<< "$labels") -eq 1 ]] || clash="$clash $name"
    done
    assert_equals "" "$clash" "each bare name is dispatched exactly once"
}

##############################################################################
# TYPE COMMANDS
##############################################################################

test_type_command_records_type_before_dockerfile() {
    setup_test
    _seed
    cd proj
    _zzc manuscript > /dev/null 2>&1 || true
    assert_file_exists "analysis/report/report.Rmd" "manuscript scaffold"
    assert_equals "manuscript" "$(_state type)" "state records type=manuscript"
    assert_equals "manuscript" "$(_state archetype)" "state keeps archetype= for older readers"
    assert_equals "true" "$(_state pdf)" "manuscript records pdf=true"
    assert_true "grep -q 'TEXCHECK' Dockerfile" "manuscript Dockerfile carries the TeX layer"
    assert_equals "rocker/tidyverse:4.6.0" "$(_from)" "default base is rocker/tidyverse"
    assert_true "grep -q 'type: manuscript' zzcollab.yaml" "project config records the type"
    teardown_test
}

test_type_command_takes_base_flag() {
    setup_test
    _seed
    cd proj
    _zzc manuscript --base rstudio > /dev/null 2>&1 || true
    assert_equals "rocker/rstudio:4.6.0" "$(_from)" "--base rstudio picks rocker/rstudio"
    assert_equals "manuscript" "$(_state type)" "type kept"
    teardown_test
}

test_base_command_takes_type_flag() {
    setup_test
    _seed
    cd proj
    _zzc rstudio --type simulation > /dev/null 2>&1 || true
    assert_equals "rocker/rstudio:4.6.0" "$(_from)" "rstudio base"
    assert_file_exists "analysis/scripts/simulation.R" "simulation scaffold"
    assert_equals "simulation" "$(_state type)" "type recorded"
    teardown_test
}

test_bare_command_rejects_other_flags_and_second_name() {
    setup_test
    _seed
    cd proj
    local rc=0 out
    out=$(_zzc manuscript rstudio 2>&1) || rc=$?
    assert_equals "2" "$rc" "two bare names exit 2"
    assert_true "grep -q 'Give one bare command' <<< \"\$out\"" "two bare names explained"
    rc=0
    _zzc manuscript --r-version 4.5.0 > /dev/null 2>&1 || rc=$?
    assert_equals "2" "$rc" "other flag exits 2"
    rc=0
    _zzc rstudio --base minimal > /dev/null 2>&1 || rc=$?
    assert_equals "2" "$rc" "base command rejects --base"
    assert_false "[[ -f DESCRIPTION ]]" "nothing scaffolded"
    teardown_test
}

test_type_command_in_existing_project() {
    setup_test
    _seed
    cd proj
    _zzc manuscript > /dev/null 2>&1 || true
    local rc=0 out
    out=$(_zzc book 2>&1) || rc=$?
    assert_equals "1" "$rc" "a different type is refused"
    assert_true "grep -q 'does not reshape' <<< \"\$out\"" "refusal explains why"
    rc=0
    _zzc manuscript > /dev/null 2>&1 || rc=$?
    assert_equals "0" "$rc" "the same type is a no-op success"
    teardown_test
}

test_base_command_in_project_without_config_base() {
    # A project made by 'init' + 'docker' records its base only in the state
    # record and the Dockerfile; a different base command must not report
    # success while the Dockerfile stays on the old base.
    setup_test
    _seed
    cd proj
    _zzc init --force > /dev/null 2>&1 || true
    _zzc docker > /dev/null 2>&1 || true
    local rc=0 out
    out=$(_zzc rstudio 2>&1) || rc=$?
    assert_equals "1" "$rc" "a different base is refused"
    assert_true "grep -q 'zzcollab docker --base rstudio' <<< \"\$out\"" "points to docker --base"
    assert_equals "rocker/tidyverse:4.6.0" "$(_from)" "Dockerfile unchanged"
    rc=0
    _zzc tidyverse > /dev/null 2>&1 || rc=$?
    assert_equals "0" "$rc" "the same base is a no-op success"
    teardown_test
}

test_type_command_gets_the_type_workflows() {
    # zzc book and zzc blog must install the same workflow set as
    # 'init --type' (render-book.yml, blog-render.yml), not the analysis set.
    setup_test
    _seed
    local t
    for t in book blog; do
        mkdir "q-$t"
        (cd "q-$t" && _zzc "$t" > /dev/null 2>&1 || true)
    done
    assert_file_exists "q-book/.github/workflows/render-book.yml" "book workflow"
    assert_false "[[ -f q-book/.github/workflows/r-package.yml ]]" "book has no r-package.yml"
    assert_file_exists "q-blog/.github/workflows/blog-render.yml" "blog workflow"
    assert_false "[[ -f q-blog/.github/workflows/r-package.yml ]]" "blog has no r-package.yml"
    teardown_test
}

test_base_typo_is_rejected() {
    setup_test
    _seed
    cd proj
    local rc=0 out
    out=$(_zzc manuscript --base tidyvrse 2>&1) || rc=$?
    assert_equals "2" "$rc" "unknown bare base exits 2"
    assert_true "grep -q 'library/tidyvrse' <<< \"\$out\"" "official-image form suggested"
    assert_false "[[ -f DESCRIPTION ]]" "nothing scaffolded"
    teardown_test
}

test_init_base_carries_into_docker() {
    setup_test
    _seed
    cd proj
    _zzc init --force --base rstudio > /dev/null 2>&1 || true
    _zzc docker > /dev/null 2>&1 || true
    assert_equals "rocker/rstudio:4.6.0" "$(_from)" "init --base rstudio, then docker"
    teardown_test
}

##############################################################################
# FLAGS AND OLD SPELLINGS
##############################################################################

test_init_type_flag_consumes_its_value() {
    setup_test
    _seed
    cd proj
    _zzc init --force --type book > /dev/null 2>&1 || true
    assert_equals "book" "$(_state type)" "init --type book"
    assert_false "[[ -f Dockerfile ]]" "the value was not dispatched as a bare command"
    teardown_test
}

test_init_archetype_flag_warns_and_works() {
    setup_test
    _seed
    cd proj
    local out
    out=$(VERBOSITY_LEVEL=1 _zzc init --force --archetype package 2>&1 || true)
    assert_true "grep -q 'archetype is deprecated' <<< \"\$out\"" "--archetype warns"
    assert_equals "package" "$(_state type)" "--archetype still sets the type"
    teardown_test
}

test_init_base_strips_tag_and_rejects_digest() {
    setup_test
    _seed
    cd proj
    local out rc=0
    out=$(VERBOSITY_LEVEL=1 _zzc init --force --base rocker/rstudio:4.5.0 2>&1 || true)
    assert_true "grep -q 'Ignoring the tag' <<< \"\$out\"" "tag dropped with a warning"
    assert_equals "rocker/rstudio" "$(bash "$ZZC" config get base true 2>/dev/null)" \
        "untagged image recorded"
    cd ..
    rm -rf proj && mkdir proj && cd proj
    out=$(_zzc init --force --base rocker/rstudio@sha256:abc 2>&1) || rc=$?
    assert_equals "1" "$rc" "digest rejected"
    assert_false "[[ -f DESCRIPTION ]]" "nothing scaffolded"
    teardown_test
}

test_strip_image_tag_keeps_registry_port() {
    assert_equals "localhost:5000/img" \
        "$(bash -c "source '$ZZCOLLAB_ROOT/lib/core.sh' >/dev/null 2>&1; strip_image_tag localhost:5000/img:4.6.0")" \
        "tag dropped, port kept"
    assert_equals "localhost:5000/img" \
        "$(bash -c "source '$ZZCOLLAB_ROOT/lib/core.sh' >/dev/null 2>&1; strip_image_tag localhost:5000/img")" \
        "untagged image with port unchanged"
}

test_config_type_key_and_archetype_fallback() {
    setup_test
    _seed
    cd proj
    printf 'defaults:\n  archetype: "book"\n' > zzcollab.yaml
    assert_equals "book" "$(bash "$ZZC" config get type true 2>/dev/null)" \
        "config get type reads a pre-rename archetype key"
    bash "$ZZC" config set-local type manuscript > /dev/null 2>&1 || true
    assert_equals "manuscript" "$(bash "$ZZC" config get type 2>/dev/null)" \
        "type wins over the old key in the same file"
    teardown_test
}

##############################################################################
# PUBLISHING REMOVED
##############################################################################

test_publishing_command_and_flags_fail_with_directions() {
    setup_test
    _seed
    cd proj
    local rc=0 out
    out=$(_zzc publishing 2>&1) || rc=$?
    assert_equals "2" "$rc" "zzc publishing exits 2"
    assert_true "grep -q \"'publishing' base was removed\" <<< \"\$out\"" "removal explained"
    assert_true "grep -q 'zzc manuscript' <<< \"\$out\"" "points to the manuscript type"
    rc=0
    bash "$ZZC" config set base publishing > /dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" "config set base publishing rejected"
    assert_false "[[ -f DESCRIPTION ]]" "nothing scaffolded"
    teardown_test
}

test_legacy_publishing_config_falls_back_to_tidyverse() {
    setup_test
    _seed
    cd proj
    _zzc init --force > /dev/null 2>&1 || true
    printf 'defaults:\n  profile_name: "publishing"\n' >> zzcollab.yaml
    local out
    out=$(VERBOSITY_LEVEL=1 _zzc docker 2>&1 || true)
    assert_equals "rocker/tidyverse:4.6.0" "$(_from)" "old publishing config builds on tidyverse"
    assert_true "grep -q \"'publishing' base was removed\" <<< \"\$out\"" "and says so"
    teardown_test
}

test_remembered_verse_base_is_kept() {
    setup_test
    _seed
    cd proj
    _zzc init --force --type manuscript > /dev/null 2>&1 || true
    sed 's|^base_image=.*|base_image=rocker/verse:4.6.0|' .zzcollab-state > s.tmp
    mv s.tmp .zzcollab-state
    _zzc docker > /dev/null 2>&1 || true
    assert_equals "rocker/verse:4.6.0" "$(_from)" "a project that recorded rocker/verse keeps it"
    teardown_test
}

##############################################################################
# RUN ALL TESTS
##############################################################################

run_test_suite
