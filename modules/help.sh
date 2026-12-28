#!/bin/bash
set -euo pipefail
##############################################################################
# ZZCOLLAB HELP MODULE
##############################################################################
#
# PURPOSE: Command reference for the zzcollab CLI.
#          Concise per-command and per-topic synopses. Deep explanations
#          live in the vignettes and docs/, not here.
#
# DEPENDENCIES: core.sh (logging)
##############################################################################

#=============================================================================
# MAIN HELP
#=============================================================================

show_help_brief() {
    cat << 'EOF'
usage: zzc <command> [options]
   or: zzc help <topic>

zzcollab - reproducible research compendium framework.
Creates R package projects with Docker, renv, and CI/CD.

Commands:
  init [--force] [--type T] [--base B] [--bare]
                        Create compendium structure (type: analysis|
                        manuscript|book|package|simulation|blog; default
                        analysis). --bare omits the R-package skeleton (R/,
                        tests/, DESCRIPTION, NAMESPACE) for a prose-only
                        compendium.
  analysis | manuscript | book | package | simulation | blog [--base B]
                        Quickstart a project of that type: init + renv +
                        docker (new project only)
  tidyverse | minimal | rstudio [--type T]
                        Quickstart on that base (new project only; switch an
                        existing one with 'docker --base NAME')
  docker [--build]      Generate/build the Docker image
  renv                  Create or update renv.lock
  nix                   Create flake.nix (Nix backend, alternative to renv)
  github [--public]     Create GitHub repo and push
  gitlab [--public]     Create GitLab repo and push (forge: gitlab)
  push [--tag T]        Push image to the configured registry (alias: dockerhub)
  status                Show reproducibility features and level (read-only)
  toggle                Interactively view and change features
  validate              Check package dependencies (via zzrenvcheck)
  verify [--full]       Confirm reproducibility: coherence, or rebuild for L3
  data                  Write a sha256 manifest of raw data (integrity toggle)
  code-quality          Install pre-commit hooks (styler + lintr)
  tests                 Scaffold tinytest unit-test infrastructure
  cloud                 Scaffold cloud-launch config (devcontainer)
  doctor [--fix]        Check workspace files are current with templates
  update [--dry-run]    Regenerate framework-managed files to current template version
  config <subcommand>   Manage configuration (get/set/list/init)
  list <profiles|libs|pkgs>
                        List available profiles and bundles
  add <feature>         Add a feature (docker, renv, nix, data, code-quality, tests, cloud, cicd, github, gitlab)
  rm <feature>          Remove a feature (docker, renv, nix, git, github, gitlab, cicd, data, code-quality, tests, cloud, all)
  uninstall [--force]   Remove the zzcollab scaffold from this directory
  help <topic>          Show detailed help for a topic

Topics: docker, profiles (bases and types), config

Daily workflow:
  mkdir myproject && cd myproject
  zzc tidyverse                # full setup
  make r                       # enter container, work in R, q() to exit
  make docker-test             # run tests
  git add . && git commit && git push

Both 'zzc' and 'zzcollab' invoke the same tool.
EOF
}

# Main help dispatcher. Called by cmd_help in zzcollab.sh.
show_help() {
    local topic="${1:-}"
    case "$topic" in
        ""|--all|-a)        show_help_brief ;;
        docker)             show_help_docker ;;
        profiles)           show_help_profiles ;;
        config)             show_help_config_topic ;;
        next-steps|next_steps) show_help_next_steps ;;
        *)
            echo "Unknown help topic: $topic"
            echo "Available topics: docker, profiles, config, next-steps"
            echo "Run 'zzc help' for the command list."
            return 1
            ;;
    esac
}

# Post-creation guidance. Also surfaced by the R wrapper zzcollab_next_steps().
show_help_next_steps() {
    cat << 'EOF'
NEXT STEPS

After zzc init / zzc <type> / zzc <base>:

  1. Build the image:        make docker-build
  2. Enter the container:    make r        (or: make docker-rstudio)
  3. Work in R; on exit, make r records packages the code uses
     (RStudio: run make snapshot, then review the renv.lock diff)
  4. Run tests:             make docker-test
  5. Validate deps:         make check-renv
  6. Commit and push:       git add . && git commit && git push
  7. (optional) Publish:    zzc github (or zzc gitlab)   zzc push

See vignette("quickstart1") for the full walkthrough.
EOF
}

#=============================================================================
# TOPIC HELP
#=============================================================================

show_help_docker() {
    cat << 'EOF'
DOCKER

  zzc docker                  Generate Dockerfile (interactive)
  zzc docker --build          Generate and build the image
  zzc docker --base BASE      Switch base: a shortcut (minimal, tidyverse,
                              rstudio) or an untagged image; updates state +
                              Dockerfile atomically
  zzc docker --base-image IMG Alias for --base
  zzc docker --profile NAME   Deprecated spelling of --base NAME
  zzc docker --no-renv        Install from DESCRIPTION (no renv.lock)
  zzc docker render           Render analysis/report/index.qmd (or report.Rmd) to PDF
  zzc docker render FILE      Render a specific .qmd/.Rmd file instead
  zzc docker render --html    ...to HTML instead

Make targets:
  make docker-build           Build image (runs check-binaries first)
  make r                      Interactive R session in the container
  make docker-rstudio         RStudio Server at http://localhost:8787
  make docker-test            Run tests in the container
  make check-binaries         Audit renv.lock for missing system deps
  make docker-render-qmd-pdf  Render the report to PDF (same as zzc docker render)
  make docker-render-qmd-html Render the report to HTML

The image provides the shared environment; renv.lock pins exact package
versions. See vignette("quickstart1") for the full workflow.
EOF
}

show_help_profiles() {
    cat << 'EOF'
BASES AND TYPES

A project has a base (the Docker image it builds on) and a type (the
scaffold and render setup). Each is also a bare command.

Bases:
  minimal     rocker/r-ver: base R, command-line only    (~650MB)
  tidyverse   rocker/tidyverse                           (~1.2GB)  [default]
  rstudio     rocker/rstudio: RStudio Server             (~980MB)
  Any other image: --base IMAGE (untagged; zzcollab adds the R version).

Types:
  analysis    Quarto analysis (HTML)                     [default]
  manuscript  R Markdown manuscript (PDF)
  book        Quarto book (PDF)
  package     R package, no report
  simulation  Simulation study script
  blog        Quarto blog post (HTML)

  zzc <type> [--base B]  New project of that type: init + renv + docker
  zzc <base> [--type T]  New project on that base
  zzc docker --base B    Existing project: switch base, regenerate Dockerfile
  zzc list profiles      Show bases with images and sizes
  zzc list libs          Show system library bundles
  zzc list pkgs          Show R package bundles

PDF output adds a TeX layer at build time; it needs a rocker base.
Bases are defined in templates/bundles.yaml.
EOF
}

show_help_config_topic() {
    cat << 'EOF'
CONFIGURATION

  zzc config list                          Show all settings
  zzc config get KEY                       Get one setting
  zzc config set KEY VALUE                 Set a user-level default
  zzc config set-local KEY VALUE           Set a project-level override
  zzc config init [--interactive]          Create the user config

Files (project overrides user):
  ~/.zzcollab/config.yaml   user defaults
  ./zzcollab.yaml           project overrides (commit to version control)

Keys: author-name, author-email, author-orcid, author-affiliation,
      github-account, dockerhub-account, base, type, r-version,
      license-type, forge, gitlab-account, gitlab-host
EOF
}
