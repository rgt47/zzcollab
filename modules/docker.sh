#!/bin/bash
set -euo pipefail
##############################################################################
# ZZCOLLAB DOCKER MODULE (Simplified)
##############################################################################
#
# PURPOSE: Docker environment generation with dynamic dependency resolution
#          - Single universal template with variable substitution
#          - System deps auto-derived from R packages
#          - Simple profile presets (base image shortcuts)
#
# DEPENDENCIES: core.sh (logging), profiles.sh (system deps)
##############################################################################


#=============================================================================
# BASE IMAGE TOOL DETECTION
#=============================================================================
# get_profile_base_image() is defined in profiles.sh (data-driven from
# bundles.yaml). Do not redefine here.
#
# What the base image already provides (pandoc, Quarto, TeX Live) is probed
# inside the image at build time by the guarded RUN blocks that
# generate_tools_install emits, not inferred from the image name. Name
# matching was wrong for any base outside the rocker set and broke on
# substrings ('tidyverse' contains 'verse'). The one name-based check left
# is this advisory: PDF support relies on rocker's install_texlive.sh, which
# only rocker images ship. The build-time guard is authoritative; this only
# lets generation warn early.
is_rocker_base_image() {
    case "$1" in
        rocker/*|docker.io/rocker/*) return 0 ;;
        *) return 1 ;;
    esac
}

# rocker_base_codename BASE_IMAGE R_VERSION
# Print the Ubuntu codename whose rocker binaries suit BASE_IMAGE, or nothing
# when the base is not rocker or rocker-derived. A rocker/* name is trusted
# and mapped from the R version. Any other image (a team image built on
# rocker, say) is probed: it counts as rocker-derived when it carries
# /rocker_scripts, which every rocker-versioned2 image ships and a derived
# image inherits. Labels are not used, because build pipelines commonly
# overwrite org.opencontainers.image.*. The codename is read from the
# image's own /etc/os-release, so the binaries match the distribution the
# image actually runs. The probe needs the image locally (generate_dockerfile
# pulls it first to resolve the digest). Returns 0 with the codename for a
# rocker or rocker-derived base, 1 for an image probed and found non-rocker,
# and 2 when the probe could not run (no runtime, or no local image).
rocker_base_codename() {
    local base_image="$1" r_version="${2:-}"
    if is_rocker_base_image "$base_image"; then
        get_ubuntu_codename "$r_version"
        return 0
    fi
    local runtime="${CONFIG_DOCKER_RUNTIME:-docker}"
    [[ "$runtime" == "apptainer" ]] && runtime="docker"
    command -v "$runtime" > /dev/null 2>&1 || return 2
    local ref="${base_image}:${r_version}" out
    # shellcheck disable=SC2016  # expanded inside the container, not here
    local script='if [ -d /rocker_scripts ] && [ -r /etc/os-release ]; then . /etc/os-release; echo "$VERSION_CODENAME"; fi'
    # amd64 first, the platform resolve_image_digest pulled; then the native
    # platform, for a team image built locally on an arm64 host.
    if ! out=$("$runtime" run --rm --pull=never --platform linux/amd64 \
            --entrypoint sh "$ref" -c "$script" 2> /dev/null); then
        out=$("$runtime" run --rm --pull=never \
            --entrypoint sh "$ref" -c "$script" 2> /dev/null) || return 2
    fi
    if [[ "$out" =~ ^[a-z]+$ ]]; then
        echo "$out"
        return 0
    fi
    return 1
}

# Resolve whether this project needs a PDF toolchain. Precedence mirrors
# base-image resolution: an explicit config value wins, then the value
# remembered from the last generation, then a default derived from the
# archetype. Remembering matters because 'zzc docker' regenerates from
# .zzcollab-state; without it, regenerating in a shell that happens not to
# load the project config would silently drop TeX from a manuscript image.
get_needs_pdf() {
    local declared="${CONFIG_PDF:-}"

    if [[ -z "$declared" && -f .zzcollab-state ]]; then
        declared=$(grep -m1 '^pdf=' .zzcollab-state 2>/dev/null | cut -d= -f2- || true)
    fi

    case "$declared" in
        true|yes|on)  echo "true";  return ;;
        false|no|off) echo "false"; return ;;
    esac

    case "${CONFIG_ARCHETYPE:-}" in
        manuscript|book) echo "true" ;;
        *)               echo "false" ;;
    esac
}

# Pinned Quarto CLI version for the install fallback below.
ZZCOLLAB_QUARTO_VERSION="${ZZCOLLAB_QUARTO_VERSION:-1.6.43}"

# Generate the complement layers: tools a project needs that the base image
# may lack. Each layer is emitted when the project needs the capability and
# probes for it inside the image at build time, so it is a no-op on a base
# that already provides it. Guards use 'if ...; then ...; fi', never
# 'A || B && C', which would run C even when A succeeds.
generate_tools_install() {
    local base_image="$1" base_rocker="${2:-}"
    local cmds=""

    # BASE_ROCKER (true/false) is what generate_dockerfile detected, which
    # covers rocker-derived images; called without it, fall back to the name.
    if [[ -z "$base_rocker" ]]; then
        base_rocker=false
        is_rocker_base_image "$base_image" && base_rocker=true
    fi

    load_config 2>/dev/null || true

    # Does this project render PDF? Resolved once and used by the Quarto and
    # TeX Live decisions below.
    local needs_pdf
    needs_pdf=$(get_needs_pdf)

    # PDF requires a rocker base: TeX Live is installed with rocker's own
    # install_texlive.sh. Check this first, in its own small layer, so a
    # non-rocker base fails in seconds rather than after the tool layers.
    # Generation can only see the image name, so it warns; the build-time
    # check is authoritative (a derived image may still carry the script).
    if [[ "$needs_pdf" == "true" ]]; then
        if [[ "$base_rocker" != "true" ]]; then
            log_warn "PDF output requires a rocker base image (rocker/tidyverse recommended); '$base_image' will fail at build time unless it is derived from a rocker image"
        fi
        local pdf_check=''
        IFS= read -r -d '' pdf_check <<'PDF_CHECK' || true
# PDF output needs TeX Live in rocker's layout. Use the base image's tree
# if it has one; otherwise it is installed below with rocker's
# install_texlive.sh, which only rocker images ship. Fail here, before any
# other layer, when neither is available.
RUN <<'TEXCHECK'
if [ -x /usr/local/texlive/bin/linux/tlmgr ]; then
  exit 0
fi
if [ ! -x /rocker_scripts/install_texlive.sh ]; then
  echo "ERROR: this project renders PDF, but the base image has no rocker" >&2
  echo "ERROR: TeX Live tree (/usr/local/texlive)" >&2
  echo "ERROR: and no /rocker_scripts/install_texlive.sh to install it." >&2
  echo "ERROR: PDF output requires a rocker base image; use rocker/tidyverse," >&2
  echo "ERROR: or set pdf to false (zzc config set-local pdf false)." >&2
  exit 1
fi
TEXCHECK

PDF_CHECK
        cmds+="$pdf_check"
    fi

    # pandoc is needed by every rmarkdown render, so the layer is always
    # emitted; it installs only when the base image lacks pandoc.
    cmds+="# Install pandoc when the base image lacks it (probed at build time).
RUN if ! command -v pandoc >/dev/null 2>&1; then \\
      apt-get update && \\
      apt-get install -y --no-install-recommends pandoc && \\
      rm -rf /var/lib/apt/lists/*; \\
    fi

"

    # The 'analysis', 'blog' and 'book' archetypes scaffold Quarto documents
    # rendered with 'quarto render', and a PDF project needs a converter as
    # well as a TeX engine. Install Quarto when the project needs it and the
    # base image lacks it.
    local needs_quarto="false"
    case "${CONFIG_ARCHETYPE:-}" in
        analysis|blog|book) needs_quarto="true" ;;
    esac
    [[ "$needs_pdf" == "true" ]] && needs_quarto="true"

    if [[ "$needs_quarto" == "true" ]]; then
        # TARGETARCH is predefined by BuildKit (amd64 / arm64) and matches
        # Quarto's release-asset suffixes; it must be declared with ARG to be
        # readable in the RUN. The apt lists are removed after gdebi, which
        # resolves the package's dependencies through them.
        cmds+="# Install the Quarto CLI when the base image lacks it (probed at build
# time). TARGETARCH keeps the asset correct on arm64 and amd64.
ARG TARGETARCH
RUN if ! command -v quarto >/dev/null 2>&1; then \\
      apt-get update && \\
      apt-get install -y --no-install-recommends wget gdebi-core && \\
      wget -q \"https://github.com/quarto-dev/quarto-cli/releases/download/v${ZZCOLLAB_QUARTO_VERSION}/quarto-${ZZCOLLAB_QUARTO_VERSION}-linux-\${TARGETARCH}.deb\" && \\
      gdebi -n \"quarto-${ZZCOLLAB_QUARTO_VERSION}-linux-\${TARGETARCH}.deb\" && \\
      rm \"quarto-${ZZCOLLAB_QUARTO_VERSION}-linux-\${TARGETARCH}.deb\" && \\
      rm -rf /var/lib/apt/lists/*; \\
    fi

"
    fi

    # qpdf and ghostscript: R CMD check uses qpdf to check PDF sizes (package
    # type), and tools::compactPDF and font embedding use ghostscript (PDF
    # projects). rocker/verse ships both; the other rocker bases do not.
    local pdf_tools=""
    if [[ "$needs_pdf" == "true" ]]; then
        pdf_tools="qpdf:qpdf gs:ghostscript"
    elif [[ "${CONFIG_ARCHETYPE:-}" == "package" ]]; then
        pdf_tools="qpdf:qpdf"
    fi
    if [[ -n "$pdf_tools" ]]; then
        local probe="" pair
        for pair in $pdf_tools; do
            probe+="if ! command -v ${pair%%:*} >/dev/null 2>&1; then pkgs=\"\$pkgs ${pair#*:}\"; fi; \\
    "
        done
        cmds+="# Install PDF utilities the base image lacks (probed at build time).
RUN pkgs=''; \\
    ${probe}if [ -n \"\$pkgs\" ]; then \\
      apt-get update && \\
      apt-get install -y --no-install-recommends \$pkgs && \\
      rm -rf /var/lib/apt/lists/*; \\
    fi

"
    fi

    # R dev-tooling install only. None of these belong in renv.lock (see the
    # package-placement white paper). languageserver (in-container LSP) is
    # installed unless disabled (zzc config set languageserver false). styler
    # and lintr are added when the code-quality feature is active, since with
    # no host R the linters must run in the container. Project packages such
    # as yaml and here are NOT installed here: they are ordinary dependencies
    # declared in DESCRIPTION and restored from renv.lock. Ncpus parallelises
    # the binary install (white paper F-8).
    local pkgs=""
    [[ "${CONFIG_LANGUAGESERVER:-true}" == "true" ]] && pkgs="'languageserver'"
    if [[ -f .pre-commit-config.yaml || "${CONFIG_FEAT_CODE_QUALITY:-off}" == "on" ]]; then
        [[ -n "$pkgs" ]] && pkgs="${pkgs}, "
        pkgs="${pkgs}'styler', 'lintr'"
    fi
    if [[ -n "$pkgs" && "$base_rocker" != "true" ]]; then
        # Off rocker these packages compile from source; their dependencies
        # xml2 and fs need these headers, which rocker's binaries do not.
        cmds+="# Build headers for the R dev tooling below (non-rocker base: source
# packages). xml2 needs libxml2-dev; fs needs libuv1-dev and pkg-config.
RUN apt-get update && \\
    apt-get install -y --no-install-recommends libxml2-dev libuv1-dev pkg-config && \\
    rm -rf /var/lib/apt/lists/*

"
    fi
    if [[ -n "$pkgs" ]]; then
        cmds+="# Install R dev tooling only (languageserver/styler/lintr, config-gated;
# never in renv.lock). Project packages come from renv::restore(), not here.
RUN R -e \"install.packages(c(${pkgs}), Ncpus = max(1L, parallel::detectCores()))\"
"
    fi

    # TeX Live is gated on the declared pdf capability, and its presence is
    # probed inside the image at build time: the install layer exits early
    # when the base already has rocker's TeX tree (rocker/verse, or any image
    # derived from a rocker TeX build). The probe is the tlmgr path, not
    # PATH: rocker disables 'tlmgr path add', so tlmgr can exist off PATH,
    # and the warm-up below assumes rocker's layout (/usr/local/texlive,
    # /opt/texlive). A TeX installed elsewhere is not accepted.
    #
    # The warm-up runs whenever PDF is needed, including on bases where TeX
    # is already present: it pre-bakes the package closure as root so the
    # non-root user never has to install LaTeX packages mid-render. This
    # block lands before the renv.lock COPY, so a lockfile change does not
    # invalidate the layer.
    if [[ "$needs_pdf" == "true" ]]; then
        cmds+="
"
        # Read into a variable rather than "$(cat <<'EOF')": bash 3.2
        # (the system bash on macOS) still scans a heredoc body inside
        # command substitution for quotes, so an apostrophe in the prose
        # below would unbalance its quote state and raise a syntax error
        # hundreds of lines further down. read -d '' sidesteps that.
        local texlive_block=''
        IFS= read -r -d '' texlive_block <<'TEXLIVE_BLOCK' || true
# Install TeX Live with rocker's own script, which the tidyverse image
# bundles and which is what rocker runs to build verse on top of tidyverse.
# Preferred over tinytex::install_tinytex(): that validates its result
# against default_inst() (~/.TinyTeX) rather than the dir= it was given, so
# it reports failure on a complete tree, and its tlmgr path add step is the
# one rocker deliberately disabled upstream. The script installs
# scheme-infraonly to /usr/local/texlive with trees under /opt/texlive,
# creates the arch-agnostic bin/linux symlink, opens the trees to
# root:staff, and appends PATH to Renviron.site so R sessions find tlmgr
# and the engines. bookdown and curl are in verse but not tidyverse.
#
# The repository argument pins TeX Live, and is not optional in practice.
# The script defaults to https://mirror.ctan.org, a redirector resolving to
# an arbitrary mirror per build. That leaves the TeX package set unpinned
# and fails outright in two observed ways: a mirror whose certificate this
# image cannot verify, and a mirror serving a TeX Live release mismatched
# against the local install, which makes tlmgr refuse to install anything.
# A frozen tlnet-final snapshot pins TeX Live the way
# RENV_CONFIG_REPOS_OVERRIDE above pins CRAN.
#
# Pinning to one host trades mirror roulette for a single point of failure,
# so try several. PINNED holds hosts serving the bit-identical snapshot,
# confirmed by comparing tlpkg/texlive.tlpdb.sha512 (2fb7adc5...), so
# substituting one for another changes nothing and needs no announcement.
# FALLBACK is the same TeX Live release but a different day's snapshot: it
# keeps a build working when the pinned hosts are down, but the package set
# is not bit-identical, so taking it is reported loudly. A rolling mirror is
# never an acceptable fallback, because unpinning silently is worse than
# failing: better to stop and let someone refresh the snapshot deliberately.
RUN <<'TEXLIVE'
set -eu
if [ -x /usr/local/texlive/bin/linux/tlmgr ]; then
  echo "TeX Live already present in the base image; skipping install."
  exit 0
fi
# Refresh the apt lists unconditionally. install_texlive.sh apt-installs
# wget, perl and xzdec, but only runs apt-get update when it detects the
# lists are empty, and that detection misses the state the pandoc and
# quarto steps above leave behind (both end with rm -rf
# /var/lib/apt/lists/*). Without this the script fails on rocker/r-ver with
# "Package 'perl' has no installation candidate" and "Unable to locate
# package xzdec". The script removes the lists again when it finishes.
apt-get update
# wget is also needed by the mirror probe below, before the script runs at
# all. rocker/tidyverse and rocker/verse ship it; r-ver and rstudio do not,
# and this step is reachable from any of them now that TeX is gated on the
# pdf capability rather than on the base image.
command -v wget >/dev/null 2>&1 || \
  apt-get install -y --no-install-recommends wget ca-certificates

PINNED='https://ftp.tu-chemnitz.de/pub/tug/historic/systems/texlive/2025/tlnet-final
https://ftp.math.utah.edu/pub/tex/historic/systems/texlive/2025/tlnet-final'
FALLBACK='https://texlive.info/tlnet-archive/2025/11/06/tlnet'

repo=''
for r in $PINNED; do
  if wget -q --spider --timeout=20 --tries=2 "$r/install-tl-unx.tar.gz"; then
    repo="$r"
    break
  fi
  echo "notice: pinned TeX Live mirror unreachable, trying next: $r"
done

if [ -z "$repo" ]; then
  for r in $FALLBACK; do
    if wget -q --spider --timeout=20 --tries=2 "$r/install-tl-unx.tar.gz"; then
      repo="$r"
      echo "WARNING: every pinned TeX Live mirror is unreachable."
      echo "WARNING: falling back to $r"
      echo "WARNING: same TeX Live release, but NOT the bit-identical"
      echo "WARNING: snapshot, so the TeX package set may differ slightly."
      break
    fi
  done
fi

if [ -z "$repo" ]; then
  echo "ERROR: no pinned TeX Live snapshot is reachable." >&2
  echo "ERROR: refusing to fall back to a rolling CTAN mirror, which would" >&2
  echo "ERROR: unpin the TeX package set and can serve a release mismatched" >&2
  echo "ERROR: against install-tl. Refresh the snapshot URLs instead." >&2
  exit 1
fi

echo "TeX Live repository: $repo"
/rocker_scripts/install_texlive.sh "$repo"
TEXLIVE

# Renviron.site (written by install_texlive.sh) only covers R sessions. Add
# the stable arch-agnostic bin/linux symlink to PATH as well so a shell-side
# 'quarto render --to pdf' finds lualatex without going through R. Emitted
# unconditionally; on a base that already has TeX it is a harmless repeat.
ENV PATH="/usr/local/texlive/bin/linux:${PATH}"

# The warm-up needs bookdown, and tinytex needs curl; rocker/verse ships
# both, rocker/tidyverse does not. Install only what is missing.
RUN R -e "for (p in c('curl', 'bookdown')) if (!requireNamespace(p, quietly = TRUE)) install.packages(p)"

TEXLIVE_BLOCK
        cmds+="$texlive_block"
        # read -d '' rather than "$(cat <<'EOF')" for the same bash 3.2
        # reason noted above: an apostrophe in the prose below would other-
        # wise unbalance the quote state inside command substitution.
        local warmup_block=''
        IFS= read -r -d '' warmup_block <<'WARMUP_BLOCK' || true
# Pre-bake the LaTeX package closure at build time (as root, where tlmgr can
# write) so PDF rendering works for the non-root user with no runtime install.
# The closure is installed in one bulk tlmgr pass: relying on tinytex to
# discover packages lazily during a render installs them one at a time, and
# each missing .sty triggers a full pdflatex recompile (~14s x ~24 packages,
# ~5 min of build). A single tlmgr call fetches them in ~20-30s; the render
# below then finds everything present and acts as a fast smoke test that also
# self-heals any package this list omits.
#
# lualatex-math and unicode-math are required because quarto renders PDF with
# lualatex by default, which the warm-up renders below also exercise. The
# earlier warm-ups covered only pdflatex and xelatex, so the first real
# 'quarto render --to pdf' was left to install them at run time.
#
# tcolorbox, pdfcol, fontawesome5, and luatexbase are Quarto's own PDF
# template dependencies (callout boxes under lualatex), not exercised by
# any of the three rmarkdown/bookdown warm-up documents below, which have
# no callout equivalent. They are pre-installed here but not self-tested
# by a render the way the rest of this list is.
RUN <<'WARMUP'
set -eu
R -e "tinytex::tlmgr_install(c('amsfonts','booktabs','setspace','multirow','wrapfig','float','colortbl','pdflscape','tabu','varwidth','threeparttable','threeparttablex','environ','trimspaces','ulem','makecell','mathtools','fancyhdr','caption','enumitem','fp','pgf','pgfplots','siunitx','lineno','lualatex-math','unicode-math','tcolorbox','pdfcol','fontawesome5','luatexbase'))"
d=/tmp/texwarmup
mkdir -p "$d"
cat > "$d/01-report.Rmd" <<'RMD'
---
title: warm-up report
output:
  bookdown::pdf_document2:
    number_sections: true
header-includes:
  - \usepackage{setspace}
---
# Section
Math $\alpha \in \mathbb{R}$ and $\sum_{i=1}^{n} x_i^2$.
```{r}
knitr::kable(head(mtcars, 3), booktabs = TRUE)
```
RMD
cat > "$d/02-kitchensink.Rmd" <<'RMD'
---
title: warm-up kitchen sink
output:
  pdf_document:
    latex_engine: xelatex
    extra_dependencies:
      - booktabs
      - longtable
      - array
      - multirow
      - wrapfig
      - float
      - colortbl
      - pdflscape
      - tabu
      - threeparttable
      - threeparttablex
      - ulem
      - makecell
      - xcolor
      - amsmath
      - amssymb
      - amsfonts
      - mathtools
      - hyperref
      - geometry
      - fancyhdr
      - caption
      - subcaption
      - graphicx
      - multicol
      - setspace
      - enumitem
      - tikz
      - pgfplots
      - siunitx
---
# Kitchen sink
Math $\mathcal{N}(\mu, \sigma^2)$.
RMD
cat > "$d/03-lualatex.Rmd" <<'RMD'
---
title: warm-up lualatex
output:
  pdf_document:
    latex_engine: lualatex
    extra_dependencies:
      - unicode-math
      - amsmath
---
# LuaLaTeX
Math $\mathcal{N}(\mu, \sigma^2)$ and $\sum_{i=1}^{n} x_i^2$.
RMD
R -e 'options(tinytex.install_packages = TRUE); for (f in list.files("/tmp/texwarmup", pattern = "[.]Rmd$", full.names = TRUE)) rmarkdown::render(f, quiet = TRUE)'
rm -rf "$d"
# Re-open the TeX trees. install_texlive.sh chmods them, but every root-run
# tlmgr call above rewrites texlive.tlpdb as root-owned 0644, which leaves
# the non-root user unable to run tlmgr at all. Without this, tinytex's
# run-time self-heal for any package the list above omits fails with
# 'open(>/usr/local/texlive/tlpkg/texlive.tlpdb) failed: Permission denied'.
chmod -R 777 /usr/local/texlive /opt/texlive
WARMUP
WARMUP_BLOCK
        cmds+="$warmup_block"
    fi

    printf '%s\n' "$cmds"
}

create_renv_lock_minimal() {
    local r_ver="$1"
    local codename snapshot default_url
    codename="$(get_ubuntu_codename "$r_ver")"
    snapshot="${PPM_SNAPSHOT:-$(date -d '1 day ago' +%Y-%m-%d 2>/dev/null || date -v-1d +%Y-%m-%d)}"
    default_url="https://packagemanager.posit.co/cran/__linux__/${codename}/${snapshot}"
    local repo_url="${2:-$default_url}"

    cat > renv.lock << EOF
{
  "R": {
    "Version": "$r_ver",
    "Repositories": [
      {
        "Name": "CRAN",
        "URL": "$repo_url"
      }
    ]
  },
  "Packages": {
    "here": {
      "Package": "here",
      "Version": "${ZZCOLLAB_DEFAULT_HERE_VERSION}",
      "Source": "Repository",
      "Repository": "RSPM"
    },
    "renv": {
      "Package": "renv",
      "Version": "${ZZCOLLAB_DEFAULT_RENV_VERSION}",
      "Source": "Repository",
      "Repository": "RSPM"
    },
    "rprojroot": {
      "Package": "rprojroot",
      "Version": "${ZZCOLLAB_DEFAULT_RPROJROOT_VERSION}",
      "Source": "Repository",
      "Repository": "RSPM"
    },
    "tinytest": {
      "Package": "tinytest",
      "Version": "${ZZCOLLAB_DEFAULT_TINYTEST_VERSION}",
      "Source": "Repository",
      "Repository": "RSPM"
    }
  }
}
EOF
    log_success "Created renv.lock (R $r_ver)"
}

# Fast path for prompt_new_workspace_setup: when a profile and R version are
# already configured, show them and offer to keep them. Echoes the chosen R
# version and returns 0 when the configured settings are used; returns 1 to
# fall through to the interactive wizard.
# Args: profile version github_account dockerhub_account project_name
_workspace_use_configured() {
    local selected_profile="$1" selected_version="$2"
    local github_account="$3" dockerhub_account="$4" project_name="$5"

    [[ -n "$selected_profile" && -n "$selected_version" ]] || return 1

    local base_image
    base_image=$(get_profile_base_image "$selected_profile")
    echo "" >&2
    echo "  Profile:    $selected_profile ($base_image)" >&2
    echo "  R version:  $selected_version" >&2
    [[ -n "$github_account" ]] && echo "  GitHub:     $github_account/$project_name" >&2
    [[ -n "$dockerhub_account" ]] && echo "  DockerHub:  $dockerhub_account/$project_name" >&2
    echo "" >&2

    local change_settings
    zzc_read -r -p "Change settings? [y/N]: " change_settings
    if [[ "$change_settings" =~ ^[Yy]$ ]]; then
        echo "" >&2
        return 1
    fi

    # Use existing settings, proceed to build
    create_renv_lock_minimal "$selected_version" >&2
    R_VERSION="$selected_version"
    BASE_IMAGE="$base_image"
    GITHUB_ACCOUNT="$github_account"
    DOCKERHUB_ACCOUNT="$dockerhub_account"
    ZZCOLLAB_BUILD_AFTER_SETUP="true"
    export R_VERSION BASE_IMAGE GITHUB_ACCOUNT DOCKERHUB_ACCOUNT ZZCOLLAB_BUILD_AFTER_SETUP
    echo "$selected_version"
    return 0
}

prompt_new_workspace_setup() {
    load_config 2>/dev/null || true

    local cran_version
    cran_version="${CONFIG_R_VERSION:-$ZZCOLLAB_DEFAULT_R_VERSION}"
    local project_name
    project_name=$(basename "$(pwd)")
    local selected_profile selected_version base_image
    local github_account dockerhub_account

    # Collect pre-configured values
    selected_profile="${PROFILE_NAME:-${CONFIG_PROFILE_NAME:-}}"
    selected_version="${R_VERSION:-${CONFIG_R_VERSION:-}}"
    github_account="${GITHUB_ACCOUNT:-${CONFIG_GITHUB_ACCOUNT:-}}"
    dockerhub_account="${DOCKERHUB_ACCOUNT:-${CONFIG_DOCKERHUB_ACCOUNT:-}}"

    # All prompts to STDERR so STDOUT only contains the version
    echo "" >&2
    echo "═══════════════════════════════════════════════════════════" >&2
    echo "  New zzcollab workspace: $project_name" >&2
    echo "═══════════════════════════════════════════════════════════" >&2

    # Fast path: reuse the configured profile + R version if the user agrees.
    if _workspace_use_configured "$selected_profile" "$selected_version" \
           "$github_account" "$dockerhub_account" "$project_name"; then
        return 0
    fi

    # Interactive setup (either no config or user wants to change)
    local step=1

    # Step 1: Profile selection
    echo "Step $step: Select a Docker profile" >&2
    ((step++))
    echo "" >&2
    echo "  [1] minimal     - Base R, command-line only (~650MB)" >&2
    echo "  [2] tidyverse   - tidyverse data analysis (~1.2GB)" >&2
    echo "  [3] rstudio     - RStudio Server (~980MB)" >&2
    echo "" >&2

    local default_profile_num=2
    [[ "$selected_profile" == "minimal" ]] && default_profile_num=1
    [[ "$selected_profile" == "rstudio" ]] && default_profile_num=3

    local profile_choice
    zzc_read -r -p "Profile [$default_profile_num]: " profile_choice
    profile_choice="${profile_choice:-$default_profile_num}"

    case "$profile_choice" in
        1) selected_profile="minimal" ;;
        2) selected_profile="tidyverse" ;;
        3) selected_profile="rstudio" ;;
        *)
            log_error "Invalid choice" >&2
            return 1
            ;;
    esac

    base_image=$(get_profile_base_image "$selected_profile")
    echo "  Selected: $selected_profile ($base_image)" >&2

    # Step 2: R version selection
    echo "" >&2
    echo "Step $step: Select R version" >&2
    ((step++))
    echo "" >&2
    echo "  Current version on CRAN: $cran_version" >&2
    echo "" >&2
    echo "  [1] Use R $cran_version (current)" >&2
    echo "  [2] Specify a different version" >&2
    echo "" >&2

    local version_choice
    zzc_read -r -p "R version [1]: " version_choice
    version_choice="${version_choice:-1}"

    case "$version_choice" in
        1)
            selected_version="$cran_version"
            ;;
        2)
            local default_ver="${selected_version:-$cran_version}"
            zzc_read -r -p "Enter R version [$default_ver]: " selected_version
            selected_version="${selected_version:-$default_ver}"
            if [[ ! "$selected_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
                log_error "Invalid version format. Expected: X.Y.Z" >&2
                return 1
            fi
            ;;
        *)
            log_error "Invalid choice" >&2
            return 1
            ;;
    esac

    # Step 3: GitHub setup (optional)
    # Try to detect the logged-in GitHub user if not already set.
    local gh_user
    gh_user=$(forge_user github 2>/dev/null) || gh_user=""
    local default_gh="${github_account:-$gh_user}"

    echo "" >&2
    echo "Step $step: GitHub repository (optional)" >&2
    ((step++))
    echo "" >&2
    if [[ -n "$default_gh" ]]; then
        zzc_read -r -p "GitHub username [$default_gh]: " github_account
        github_account="${github_account:-$default_gh}"
    else
        zzc_read -r -p "GitHub username (blank to skip): " github_account
    fi

    # Step 4: DockerHub setup (optional)
    local default_docker="${dockerhub_account:-$github_account}"
    echo "" >&2
    echo "Step $step: DockerHub (optional)" >&2
    ((step++))
    echo "" >&2
    if [[ -n "$default_docker" ]]; then
        zzc_read -r -p "DockerHub username [$default_docker]: " dockerhub_account
        dockerhub_account="${dockerhub_account:-$default_docker}"
    else
        zzc_read -r -p "DockerHub username (blank to skip): " dockerhub_account
    fi

    # Save to config
    echo "" >&2
    zzc_read -r -p "Save as defaults? [Y/n]: " save_config
    # shellcheck disable=SC2154  # save_config set by zzc_read
    if [[ ! "$save_config" =~ ^[Nn]$ ]]; then
        config_set "base" "$selected_profile" >&2
        config_set "r-version" "$selected_version" >&2
        [[ -n "$github_account" ]] && config_set "github-account" "$github_account" >&2
        [[ -n "$dockerhub_account" ]] && config_set "dockerhub-account" "$dockerhub_account" >&2
    fi

    create_renv_lock_minimal "$selected_version" >&2

    # Export for Dockerfile generation
    R_VERSION="$selected_version"
    BASE_IMAGE="$base_image"
    GITHUB_ACCOUNT="$github_account"
    DOCKERHUB_ACCOUNT="$dockerhub_account"
    ZZCOLLAB_BUILD_AFTER_SETUP="true"
    export R_VERSION BASE_IMAGE GITHUB_ACCOUNT DOCKERHUB_ACCOUNT ZZCOLLAB_BUILD_AFTER_SETUP

    echo "$selected_version"
}

extract_r_version() {
    if [[ -n "${R_VERSION:-}" ]]; then
        echo "$R_VERSION"
        return 0
    fi

    if [[ ! -f "renv.lock" ]]; then
        if [[ -t 0 ]] || [[ "${ZZCOLLAB_ACCEPT_DEFAULTS:-false}" == "true" ]]; then
            prompt_new_workspace_setup
            return $?
        else
            log_error "R version not specified and renv.lock not found"
            log_error "Use: zzcollab docker --r-version 4.4.0"
            log_error "Or:  zzcollab config set r-version 4.4.0"
            return 1
        fi
    fi

    local r_version
    if command -v jq >/dev/null 2>&1; then
        r_version=$(jq -r '.R.Version // empty' renv.lock 2>/dev/null)
    else
        r_version=$(grep -A 5 '"R"' renv.lock 2>/dev/null | grep '"Version"' | head -1 | sed 's/.*"\([0-9.]*\)".*/\1/')
    fi

    if [[ -z "$r_version" ]]; then
        log_error "Could not extract R version from renv.lock"
        return 1
    fi

    log_info "R version from renv.lock: $r_version"
    echo "$r_version"
}

#=============================================================================
# R PACKAGE EXTRACTION
#=============================================================================
# Self-contained package detection for Dockerfile system-dep derivation.
# (Dependency validation proper is handled by the zzrenvcheck R package.)

# File types scanned and paths skipped when detecting package usage.
_DOCKER_FILE_EXTENSIONS=("R" "Rmd" "qmd" "Rnw")
_DOCKER_SKIP_FILES=("*/README.Rmd" "*/README.md" "*/CLAUDE.md" "*/examples/*" "*/renv/*" "*/.git/*")

# Scan code files for library()/require()/pkg::/@importFrom/@import usages.
extract_code_packages() {
    local dirs=("$@")
    # Build the find expression as arrays so patterns/paths are passed as
    # literal arguments -- no eval, no word-splitting on whitespace/globs.
    local name_args=() exclude_args=() ext skip
    for ext in "${_DOCKER_FILE_EXTENSIONS[@]}"; do
        [[ ${#name_args[@]} -gt 0 ]] && name_args+=(-o)
        name_args+=(-name "*.$ext")
    done
    for skip in "${_DOCKER_SKIP_FILES[@]}"; do
        exclude_args+=(! -path "$skip")
    done

    # Single awk pass per file replaces the previous four grep|sed pipelines
    # (each spawning 2-3 processes). One pass emits library()/require() args,
    # pkg:: references, and roxygen @import/@importFrom targets. Using \047
    # (octal single quote) is portable across GNU and BSD awk, unlike the old
    # sed which silently dropped single-quoted args on BSD/macOS.
    while IFS= read -r file; do
        [[ -f "$file" ]] || continue
        awk '
            /@importFrom[[:space:]]+[a-zA-Z]/ {
                if (match($0, /@importFrom[[:space:]]+[a-zA-Z0-9.]+/)) {
                    s = substr($0, RSTART, RLENGTH); sub(/@importFrom[[:space:]]+/, "", s); print s
                }
            }
            /@import[[:space:]]+[a-zA-Z]/ {
                if ($0 !~ /@importFrom/ && match($0, /@import[[:space:]]+[a-zA-Z0-9.]+/)) {
                    s = substr($0, RSTART, RLENGTH); sub(/@import[[:space:]]+/, "", s); print s
                }
            }
            /^[[:space:]]*#/ { next }
            {
                tmp = $0
                while (match(tmp, /(library|require)[[:space:]]*\([[:space:]]*["\047]?[a-zA-Z][a-zA-Z0-9.]*/)) {
                    s = substr(tmp, RSTART, RLENGTH); sub(/.*\([[:space:]]*["\047]?/, "", s); print s
                    tmp = substr(tmp, RSTART + RLENGTH)
                }
                tmp = $0
                while (match(tmp, /[a-zA-Z][a-zA-Z0-9.]*::/)) {
                    s = substr(tmp, RSTART, RLENGTH); sub(/::$/, "", s); print s
                    tmp = substr(tmp, RSTART + RLENGTH)
                }
            }
        ' "$file" 2>/dev/null || true
    done < <(find "${dirs[@]}" -type f \( "${name_args[@]}" \) "${exclude_args[@]}" 2>/dev/null)
}

# Extract a comma-separated DESCRIPTION field (e.g. Imports), one pkg per line.
parse_description_field() {
    local field="$1"
    [[ -f "DESCRIPTION" ]] || return 0
    awk -v f="$field" '
    BEGIN { in_field=0; content="" }
    $0 ~ "^"f":" { in_field=1; content=$0; next }
    in_field && /^[[:space:]]/ { content=content " " $0; next }
    in_field && /^[A-Z]/ { in_field=0 }
    END {
        if (content) {
            gsub("^"f":[[:space:]]*", "", content)
            gsub(/\([^)]*\)/, "", content)
            gsub(/[[:space:]]+/, " ", content)
            gsub(/,/, "\n", content)
            print content
        }
    }
    ' DESCRIPTION | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$' | sort -u
}

parse_description_imports() { parse_description_field "Imports"; }

# List package names from renv.lock (requires jq).
parse_renv_lock() {
    command -v jq &>/dev/null || { log_warn "jq not found"; return 0; }
    [[ -f "renv.lock" ]] || return 0
    jq -r '.Packages | keys[]' renv.lock 2>/dev/null | grep -v '^$' | sort -u || true
}

# Package-name filters for _is_valid_pkg (R base packages and heuristic noise).
_DOCKER_BASE_PKGS=" base utils stats graphics grDevices methods datasets tools grid parallel "
_DOCKER_SKIP_PKGS=" package pkg mypackage myproject yourpackage project data result output input test example sample demo template local any all none foo bar baz renv "

# Filter a package name. The length filter ($2 = "strict") suppresses noise
# from the heuristic code scan only; names sourced from renv.lock or
# DESCRIPTION are authoritative and must not be dropped for being short
# (e.g. sf, sp, V8, XML, gsl, gmp, png, bz2, fs, BH). Defined at file scope so
# it is not re-created on every extract_r_packages call.
_is_valid_pkg() {
    local p="$1" mode="${2:-}"
    [[ -z "$p" ]] && return 1
    [[ "$mode" == "strict" && ${#p} -lt 3 ]] && return 1
    [[ "$_DOCKER_BASE_PKGS" == *" $p "* ]] && return 1
    [[ "$_DOCKER_SKIP_PKGS" == *" $p "* ]] && return 1
    [[ "$p" =~ ^[a-zA-Z][a-zA-Z0-9.]*$ ]] && return 0
    return 1
}

extract_r_packages() {
    local packages=()

    # 1. Scan code files (heuristic — apply the length filter). '.' already
    # covers R/, scripts/, analysis/; listing them again just re-traverses.
    while IFS= read -r pkg; do
        _is_valid_pkg "$pkg" strict && packages+=("$pkg")
    done < <(extract_code_packages "." 2>/dev/null)

    # 2. Add packages from DESCRIPTION (authoritative — no length filter)
    while IFS= read -r pkg; do
        _is_valid_pkg "$pkg" && packages+=("$pkg")
    done < <(parse_description_imports 2>/dev/null)

    # 3. Add packages from renv.lock (authoritative — no length filter)
    while IFS= read -r pkg; do
        _is_valid_pkg "$pkg" && packages+=("$pkg")
    done < <(parse_renv_lock 2>/dev/null)

    # Deduplicate and sort
    [[ ${#packages[@]} -gt 0 ]] && printf '%s\n' "${packages[@]}" | sort -u
}

#=============================================================================
# SYSTEM DEPS DERIVATION
#=============================================================================

derive_system_deps() {
    [[ $# -eq 0 ]] && { echo ""; return 0; }

    local packages=("$@")
    local all_deps=()

    for pkg in "${packages[@]}"; do
        local deps
        deps=$(get_package_build_deps "$pkg" 2>/dev/null) || continue
        if [[ -n "$deps" ]]; then
            # shellcheck disable=SC2206
            all_deps+=($deps)
        fi
    done

    if [[ ${#all_deps[@]} -eq 0 ]]; then
        echo ""
        return 0
    fi

    printf '%s\n' "${all_deps[@]}" | sort -u | paste -sd' ' -
}

# Libraries already present in "full" rocker bases (tidyverse/verse/rstudio/
# shiny), which build the tidyverse from source and so ship the standard build
# toolchain and the common -dev libraries. A package whose only system needs are
# in this set requires no extra apt layer on those bases.
BASE_PROVIDED_SYSLIBS="build-essential pkg-config \
libcurl4-openssl-dev libssl-dev libxml2-dev libxslt1-dev \
libfontconfig1-dev libfreetype6-dev libfribidi-dev libharfbuzz-dev \
libjpeg-dev libpng-dev libtiff-dev libcairo2-dev libxt-dev \
libicu-dev zlib1g-dev libblas-dev liblapack-dev"

# Remove base-provided libraries from a space-separated dep list, returning the
# genuinely-extra libraries (sorted, deduplicated) or the empty string.
filter_base_provided_deps() {
    local deps="$1" out=() d
    for d in $deps; do
        case " $BASE_PROVIDED_SYSLIBS " in
            *" $d "*) : ;;
            *) out+=("$d") ;;
        esac
    done
    [[ ${#out[@]} -gt 0 ]] && printf '%s\n' "${out[@]}" | sort -u | paste -sd' ' -
}

generate_system_deps_install() {
    local deps="$1" base_image="${2:-}"

    # On a full base (tidyverse/verse/rstudio/shiny) the build toolchain and the
    # common -dev libraries are already present; drop them and emit an apt layer
    # only for genuinely-extra libraries (for example libgdal-dev, libudunits2-
    # dev). On a minimal base, emit the standard toolchain preamble plus deps.
    local full_base="false"
    case "$base_image" in
        *tidyverse*|*verse*|*rstudio*|*shiny*) full_base="true" ;;
    esac

    if [[ "$full_base" == "true" ]]; then
        deps=$(filter_base_provided_deps "$deps")
        if [[ -z "$deps" ]]; then
            echo "# No additional system dependencies required"
            return 0
        fi
        cat << EOF
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \\
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \\
    set -ex && \\
    apt-get update && \\
    apt-get install -y --no-install-recommends \\
        $deps && \\
    rm -rf /var/lib/apt/lists/*
EOF
        return 0
    fi

    if [[ -z "$deps" ]]; then
        echo "# No additional system dependencies required"
        return 0
    fi

    cat << EOF
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \\
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \\
    set -ex && \\
    apt-get update && \\
    apt-get install -y --no-install-recommends \\
        build-essential pkg-config \\
        libcurl4-openssl-dev libssl-dev libxml2-dev \\
        $deps && \\
    rm -rf /var/lib/apt/lists/*
EOF
}

# Write tooling.lock: a JSON file recording the pinned versions of tools
# used outside of renv. zzrenvcheck is not in the image; make
# ensure-zzrenvcheck reads its tag from this file and installs that release
# unless one at least as new is already installed.
# This file serves as the content-addressed record called for by R-5.
write_tooling_lock() {
    local r_version="$1" image_digest="${2:-}"
    local tag="${ZZRENVCHECK_TAG:-v0.11.2}"
    local snapshot="${PPM_SNAPSHOT:-$(date -d '1 day ago' +%Y-%m-%d 2>/dev/null || date -v-1d +%Y-%m-%d)}"
    local digest_field
    if [[ -n "$image_digest" ]]; then
        digest_field="\"${image_digest}\""
    else
        digest_field="null"
    fi

    cat > tooling.lock << EOF
{
  "generated": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "r_version": "${r_version}",
  "base_image_digest": ${digest_field},
  "ppm_snapshot": "${snapshot}",
  "tools": {
    "zzrenvcheck": {
      "source": "github",
      "ref": "rgt47/zzrenvcheck@${tag}",
      "tag": "${tag}",
      "installed_by": "make ensure-zzrenvcheck: this release or newer, host or tools library; not in the image"
    }
  }
}
EOF
    log_info "  Wrote tooling.lock (zzrenvcheck ${tag})"
}

#=============================================================================
# DOCKERFILE GENERATION
#=============================================================================

generate_dockerfile() {
    local base_image="${BASE_IMAGE:-}"
    local r_version="${R_VERSION:-}"
    local project_name="${PROJECT_NAME:-$(basename "$(pwd)")}"
    local triggered_wizard=false

    log_info "Generating Dockerfile..."

    # Load config to get profile settings
    load_config 2>/dev/null || true

    if [[ -z "$r_version" ]]; then
        # Check if we'll trigger the wizard (no renv.lock and interactive)
        if [[ ! -f "renv.lock" ]] && [[ -t 0 ]]; then
            triggered_wizard=true
        fi
        r_version=$(extract_r_version) || return 1
        # Wizard exports don't persist from subshell - reload config
        if [[ "$triggered_wizard" == "true" ]]; then
            ZZCOLLAB_BUILD_AFTER_SETUP="true"
            load_config 2>/dev/null || true
        fi
    fi

    # Use profile from config if base_image not explicitly set, else the
    # one default base shared with cmd_init and cmd_docker.
    if [[ -z "$base_image" ]]; then
        if [[ -n "${CONFIG_PROFILE_NAME:-}" ]]; then
            base_image=$(get_profile_base_image "$CONFIG_PROFILE_NAME")
        else
            base_image="$ZZCOLLAB_DEFAULT_BASE_IMAGE"
        fi
    fi


    log_info "  Base image: ${base_image}:${r_version}"

    local r_packages=()
    while IFS= read -r pkg; do
        [[ -n "$pkg" ]] && r_packages+=("$pkg")
    done < <(extract_r_packages)
    log_info "  Found ${#r_packages[@]} R packages (from code + DESCRIPTION + renv.lock)"

    local system_deps=""
    if [[ ${#r_packages[@]} -gt 0 ]]; then
        system_deps=$(derive_system_deps "${r_packages[@]}")
    fi
    if [[ -n "$system_deps" ]]; then
        log_info "  System deps: $system_deps"
    else
        log_info "  No additional system deps required"
    fi

    local system_deps_install
    system_deps_install=$(generate_system_deps_install "$system_deps" "$base_image")

    local deps_comment="Packages: (none)"
    if [[ ${#r_packages[@]} -gt 5 ]]; then
        deps_comment="Packages: ${r_packages[*]:0:5}..."
    elif [[ ${#r_packages[@]} -gt 0 ]]; then
        deps_comment="Packages: ${r_packages[*]}"
    fi

    # Resolve the base-image digest for content-addressed pinning (R-2).
    # Without a digest the FROM line falls back to a mutable tag, and the
    # project looks pinned when it is not. Stop unless the user opted in.
    # Resolved before the tool layers because the pull it does also lets
    # rocker_base_codename probe the image for rocker ancestry.
    local image_digest
    image_digest=$(resolve_image_digest "${base_image}:${r_version}")
    if [[ -z "$image_digest" ]]; then
        if [[ "${ZZCOLLAB_ALLOW_UNPINNED:-false}" != "true" ]]; then
            log_error "Could not resolve a digest for ${base_image}:${r_version}; refusing to write an unpinned FROM line."
            log_error "Start ${CONFIG_DOCKER_RUNTIME:-docker} (or restore network access) and retry, or pass --allow-unpinned"
            log_error "(ZZCOLLAB_ALLOW_UNPINNED=true) to write a tag-only FROM, recorded as unpinned."
            return 1
        fi
        log_warn "Writing an UNPINNED FROM line (${base_image}:${r_version}, no digest); --allow-unpinned was given."
        log_warn "tooling.lock records base_image_digest: null; 'zzc verify' will warn until the digest is pinned."
    fi

    # The outcome for a non-rocker/* name decides between binaries and a
    # much slower source build, so it is shown at every verbosity.
    local rocker_codename="" base_rocker=false probe_rc=0
    rocker_codename=$(rocker_base_codename "$base_image" "$r_version") || probe_rc=$?
    [[ -n "$rocker_codename" ]] && base_rocker=true
    if ! is_rocker_base_image "$base_image"; then
        case "$probe_rc" in
            0) echo "  ${base_image} is rocker-derived (Ubuntu ${rocker_codename}): R packages install as prebuilt binaries" >&2 ;;
            1) echo "  ${base_image} is not rocker-derived (no /rocker_scripts): R packages build from source" >&2 ;;
            *) log_warn "Could not inspect ${base_image}:${r_version} (no container runtime or no local image); treating it as non-rocker, so R packages build from source" ;;
        esac
    fi

    local tools_install
    tools_install=$(generate_tools_install "$base_image" "$base_rocker")
    log_info "  Tools: pandoc, languageserver, yaml (as needed)"

    generate_dockerfile_inline "$base_image" "$r_version" \
        "$system_deps_install" "$tools_install" \
        "$deps_comment" "$image_digest" "$rocker_codename"

    # Write a tooling lockfile recording the pinned tool versions (R-5).
    write_tooling_lock "$r_version" "$image_digest"

    # Write project marker so _zzcollab_root() can detect this directory.
    touch .zzcollab

    prompt_docker_build "$project_name" "$r_version"
    return $?
}

prompt_docker_build() {
    local project_name="$1" r_version="$2"

    # Only prompt if coming from new workspace setup and in interactive terminal
    if [[ "${ZZCOLLAB_BUILD_AFTER_SETUP:-}" == "true" ]] && [[ -t 0 ]]; then
        echo ""
        zzc_read -r -p "Build Docker image now? [Y/n]: " build_now
        # shellcheck disable=SC2154  # build_now set by zzc_read
        if [[ ! "$build_now" =~ ^[Nn]$ ]]; then
            if make docker-build; then
                echo ""
                log_success "Docker image built: $project_name"
                echo ""
                echo "Start container with:"
                echo "  make r          # Interactive R session"
                echo "  make rstudio    # RStudio at localhost:8787"
            else
                log_error "Docker build failed"
                echo "Check the output above for errors."
                echo "Retry with: make docker-build"
            fi
        else
            echo ""
            echo "Build later with: make docker-build"
        fi
        unset ZZCOLLAB_BUILD_AFTER_SETUP
    else
        log_info "  Build with: make docker-build"
    fi
    return 0
}

# Resolve the repo digest for a pulled image tag so the Dockerfile FROM line
# can be pinned by content address rather than by mutable tag.
# Returns the full sha256:... string, or an empty string if the container
# runtime is not available or the pull fails (caller must handle the
# degraded case). Uses the configured runtime: docker, or podman, which
# accepts the same pull/inspect flags; apptainer builds its SIF from a
# docker image, so it resolves with docker.
resolve_image_digest() {
    local image_ref="$1"
    local digest runtime

    [[ -z "${CONFIG_DOCKER_RUNTIME:-}" ]] && load_config 2>/dev/null || true
    runtime="${CONFIG_DOCKER_RUNTIME:-docker}"
    [[ "$runtime" == "apptainer" ]] && runtime="docker"

    if ! command -v "$runtime" > /dev/null 2>&1; then
        log_warn "${runtime} not found; base-image digest not pinned (R-2)"
        echo ""
        return 0
    fi

    # Pull the amd64 image to resolve the manifest list digest. Some rocker
    # images (e.g. verse) are amd64-only, so --platform linux/amd64 avoids a
    # "no matching manifest for linux/arm64" error on Apple Silicon. For
    # multi-arch images (tidyverse, rstudio, r-ver), docker inspect RepoDigests
    # returns the manifest list digest, which is platform-agnostic; a FROM line
    # pinned to it resolves the correct platform at build time via --platform.
    log_info "  Pulling ${image_ref} (linux/amd64) to resolve digest..."
    if ! "$runtime" pull --platform linux/amd64 "$image_ref" > /dev/null 2>&1; then
        log_warn "Could not pull ${image_ref} with ${runtime}; base-image digest not pinned (R-2)"
        echo ""
        return 0
    fi

    digest=$("$runtime" inspect --format '{{index .RepoDigests 0}}' "$image_ref" 2>/dev/null || true)
    # RepoDigests entry is "name@sha256:..." -- extract just the sha256 part
    digest="${digest##*@}"
    echo "$digest"
}

# Map an R version string (e.g. "4.4.2") to the Ubuntu codename of the
# rocker/r-ver image for that release, which selects the matching Posit
# Package Manager binary repository. The boundaries fall inside minor
# releases, so the patch level matters. Source: the FROM line of each
# dockerfiles/r-ver_<version>.Dockerfile in rocker-org/rocker-versioned2
# (checked 2026-12-28):
#   4.0.0 - 4.2.1  ubuntu:focal (20.04)
#   4.2.2 - 4.4.1  ubuntu:jammy (22.04)
#   4.4.2 - 4.6.1  ubuntu:noble (24.04)
#   4.6.2          ubuntu:resolute (26.04)
# Versions after 4.6.2 default to resolute. Unparseable input defaults to
# noble, the base of the default R version.
get_ubuntu_codename() {
    local r_version="$1"
    local major minor patch
    IFS=. read -r major minor patch _ <<< "$r_version"
    if [[ ! "$major" =~ ^[0-9]+$ || ! "$minor" =~ ^[0-9]+$ ]]; then
        echo "noble"
        return 0
    fi
    [[ "$patch" =~ ^[0-9]+$ ]] || patch=0
    local n=$(( major * 10000 + minor * 100 + patch ))
    if (( n < 40202 )); then
        echo "focal"
    elif (( n < 40402 )); then
        echo "jammy"
    elif (( n < 40602 )); then
        echo "noble"
    else
        echo "resolute"
    fi
}

generate_dockerfile_inline() {
    local base_image="$1" r_version="$2" system_deps_install="$3"
    local tools_install="$4" deps_comment="$5" image_digest="${6:-}"
    local rocker_codename="${7:-}"
    local ppm_snapshot ppm_url from_spec
    # ROCKER_CODENAME comes from rocker_base_codename (rocker or
    # rocker-derived base); called without it, fall back to the name.
    if [[ -z "$rocker_codename" ]] && is_rocker_base_image "$base_image"; then
        rocker_codename="$(get_ubuntu_codename "$r_version")"
    fi
    ppm_snapshot="${PPM_SNAPSHOT:-$(date -d '1 day ago' +%Y-%m-%d 2>/dev/null || date -v-1d +%Y-%m-%d)}"
    # Binary URLs are keyed to the Ubuntu release of a rocker or
    # rocker-derived base (rocker_base_codename). Any other base may run a different distribution,
    # where those binaries can fail to load, so it gets the same dated
    # snapshot as source packages: slower to install, always correct.
    # renv rewrites a PPM URL into a binary URL for the distribution it
    # detects, which fails for one PPM does not build for (e.g. Debian
    # testing in r-base), so that rewriting is turned off for source URLs.
    local source_env="" derived_guard=""
    if [[ -n "$rocker_codename" ]]; then
        ppm_url="https://packagemanager.posit.co/cran/__linux__/${rocker_codename}/${ppm_snapshot}"
        if ! is_rocker_base_image "$base_image"; then
            derived_guard="# ${base_image} was detected as rocker-derived (Ubuntu ${rocker_codename})
# when this file was generated, so R packages install as rocker binaries.
# Fail at once if the image no longer matches (an unpinned tag that moved).
RUN if [ ! -d /rocker_scripts ]; then \\
      echo 'ERROR: base image is no longer rocker-derived (no /rocker_scripts); regenerate with: zzc docker' >&2; exit 1; \\
    fi; \\
    . /etc/os-release; \\
    if [ \"\$VERSION_CODENAME\" != '${rocker_codename}' ]; then \\
      echo \"ERROR: base image runs Ubuntu \$VERSION_CODENAME, not ${rocker_codename}; regenerate with: zzc docker\" >&2; exit 1; \\
    fi

"
        fi
    else
        ppm_url="https://packagemanager.posit.co/cran/${ppm_snapshot}"
        source_env="    RENV_CONFIG_PPM_ENABLED=FALSE \\
"
    fi

    # Pin the FROM line to a content-addressed digest when available (R-2).
    # Fallback to tag-only reference if digest resolution was skipped.
    if [[ -n "$image_digest" ]]; then
        from_spec="${base_image}:${r_version}@${image_digest}"
    else
        from_spec="${base_image}:${r_version}"
    fi

    # Self-adapting dependency install: branch on renv.lock presence at
    # generation time (a true build-time branch is blocked by Docker's
    # inability to COPY an optionally-present file; see the toggle plan).
    # renv mode restores the lockfile; DESCRIPTION mode installs declared
    # dependencies from DESCRIPTION against the dated snapshot pinned above.
    # The choice is recorded as INSTALL_MODE (ARG + LABEL) so the image is
    # self-describing rather than silently context-dependent.
    local install_mode install_block
    if [[ -f renv.lock ]]; then
        install_mode="renv"
        install_block=$(cat <<'IRENV'
RUN R -e "install.packages('renv'); if (!requireNamespace('renv', quietly = TRUE)) quit(status = 1)"
# 0777 so the non-root run user can hydrate/snapshot into the library (F-2);
# single-user research container, so world-writable here is acceptable.
RUN mkdir -p /opt/renv/library /opt/renv/cache && chmod 777 /opt/renv/library /opt/renv/cache
COPY renv.lock renv.lock
# RENV_LOCK_HASH is passed by the builder as a digest of renv.lock. Declaring
# it here and referencing it in the RUN below makes the restore layer's cache
# key depend on the lockfile content, so renv::restore() re-runs whenever
# renv.lock changes. This guards against BuildKit serving a stale restore
# layer, which would otherwise bake a library that silently diverges from the
# lockfile (and from the image's content-addressable hash label).
ARG RENV_LOCK_HASH=unknown
# renv::init creates the platform-specific library directory structure that
# renv::restore() requires to link packages from the cache.
# renv itself is restored too, so the project library holds the renv version
# renv.lock records. Excluding it (as an earlier build-time optimization did)
# left the snapshot-current renv in the image and triggered a version-mismatch
# warning at every session start. When the locked renv has no binary at the
# PPM snapshot it builds from source; that cost is paid only when this layer
# rebuilds, and renv::record() of a newer version avoids it.
RUN echo "renv.lock hash: ${RENV_LOCK_HASH}" && \
    R -e "renv::init(bare=TRUE, force=TRUE, restart=FALSE); renv::restore()"
IRENV
)
    else
        install_mode="description"
        install_block=$(cat <<'IDESC'
COPY DESCRIPTION DESCRIPTION
# No renv.lock: install declared dependencies from DESCRIPTION against the
# dated PPM snapshot pinned above (no renv; pak resolves Imports/Suggests).
RUN R -e "install.packages('pak'); pak::local_install_deps(root = '.', dependencies = TRUE)"
IDESC
)
    fi

    rm -f Dockerfile
    cat > Dockerfile << EOF
# syntax=docker/dockerfile:1.4
# zzcollab Dockerfile v${ZZCOLLAB_TEMPLATE_VERSION}

# BASE_IMAGE is parsed out of this file by the project Makefile ('make r'
# derives the profile label from it); keep it even though the FROM below uses
# a fully-substituted literal and does not reference the ARG.
ARG BASE_IMAGE=${base_image}

FROM ${from_spec}

# OCI image labels for reproducibility provenance and tooling integration.
# base_digest records the resolved sha256 of the rocker base at build time;
# ppm_snapshot records the dated PPM URL used to pin package binaries. The
# image.created label is deliberately not written here: a timestamp in this
# file would change its text, and so any hash of it, on every regeneration.
# 'zzcollab rebuild' adds it as a build-time --label instead.
LABEL org.opencontainers.image.licenses="GPL-3.0-or-later" \\
      zzcollab.template.version="${ZZCOLLAB_TEMPLATE_VERSION}" \\
      zzcollab.r.version="${r_version}" \\
      zzcollab.base.image="${base_image}:${r_version}" \\
      zzcollab.base.digest="${image_digest:-unknown}" \\
      zzcollab.ppm.snapshot="${ppm_snapshot}" \\
      zzcollab.install.mode="${install_mode}"

ARG USERNAME=analyst
ARG DEBIAN_FRONTEND=noninteractive

# RENV_PATHS_LIBRARY is outside the project bind-mount so the baked library
# is not shadowed at runtime. ZZCOLLAB_AUTO_RESTORE=false disables the
# startup restore so the image library is authoritative. OMP_NUM_THREADS=1
# runs OpenMP-threaded code (including OpenMP builds of OpenBLAS) serially,
# so reduction order, and hence floating-point results, does not depend on
# the host's core count. OPENBLAS_NUM_THREADS and MKL_NUM_THREADS do the
# same for pthreads builds of OpenBLAS and for MKL, which do not read
# OMP_NUM_THREADS. Override per run if speed matters more than bit-level
# agreement.
ENV LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 TZ=UTC \\
    OMP_NUM_THREADS=1 \\
    OPENBLAS_NUM_THREADS=1 \\
    MKL_NUM_THREADS=1 \\
    RENV_PATHS_LIBRARY=/opt/renv/library \\
    RENV_PATHS_CACHE=/opt/renv/cache \\
    RENV_CONFIG_REPOS_OVERRIDE="${ppm_url}" \\
${source_env}    ZZCOLLAB_CONTAINER=true \\
    ZZCOLLAB_INSTALL_MODE=${install_mode} \\
    ZZCOLLAB_AUTO_RESTORE=false \\
    XDG_CACHE_HOME=/tmp

${derived_guard}${system_deps_install}

# Configure R to use the dated Posit Package Manager snapshot. The site
# profile is located with 'R RHOME' rather than rocker's fixed
# /usr/local/lib/R, so Debian-layout bases such as r-base work too.
RUN echo 'options(repos = c(CRAN = "${ppm_url}"))' \\
        >> "\$(R RHOME)/etc/Rprofile.site" && \\
    echo 'options(HTTPUserAgent = sprintf("R/%s R (%s)", getRversion(), paste(getRversion(), R.version["platform"], R.version["arch"], R.version["os"])))' \\
        >> "\$(R RHOME)/etc/Rprofile.site"

${tools_install}

# Disable renv sandbox so rocker's site-library packages (tidyverse, etc.)
# remain visible alongside the renv project library. Placed after tools_install
# (which contains the LaTeX WARMUP) to avoid busting its BuildKit cache layer
# on every config change.
RUN echo 'options(renv.config.sandbox.enabled = FALSE)' \\
        >> "\$(R RHOME)/etc/Rprofile.site"

# Dependency install (self-adapting, INSTALL_MODE=${install_mode}). The block
# below is emitted by generation-time branch on renv.lock presence. In renv
# mode, tools_install above runs BEFORE renv::init so IDE tools are in the
# system library; renv::init then activates renv and routes later installs to
# RENV_PATHS_LIBRARY.
${install_block}

# Make the baked renv library discoverable to R sessions started OUTSIDE the
# project root. 'quarto render analysis/report' (archetype: book) spawns R with
# the working directory inside analysis/report/, which has no project .Rprofile to
# source renv/activate.R, so renv never puts /opt/renv/library on .libPaths().
# Rprofile.site is sourced regardless of cwd, so add the baked library here.
# Guarded by dir.exists, so non-renv (e.g. minimal) images are unaffected. Does
# not touch 'Rscript --vanilla' sessions (they skip the site file); the render
# CI heredoc keeps its own .libPaths() shim for that reason.
RUN echo 'local({ lib <- Sys.glob(file.path(Sys.getenv("RENV_PATHS_LIBRARY", "/opt/renv/library"), "*", "*", "*"))[1]; if (length(lib) == 1L && !is.na(lib) && nzchar(lib) && dir.exists(lib)) .libPaths(unique(c(lib, .libPaths()))) })' \\
        >> "\$(R RHOME)/etc/Rprofile.site"

# zzrenvcheck is a validation tool, not a project dependency, and is not
# installed here: make ensure-zzrenvcheck installs it on the host (or into a
# per-user tools library) at the tag recorded in tooling.lock.


# Create non-root user, in the 'staff' group. rocker/verse owns its TeX tree
# (/opt/texlive, /usr/local/texlive) as root:staff and makes it group-writable,
# so a render that installs LaTeX packages at run time (tinytex) needs the run
# user to be in 'staff'; otherwise tlmgr/fmtutil fail with permission errors.
# Own the renv library AND cache (populated as root by the restore above) so the
# run user can hydrate/snapshot into them; the earlier chmod is non-recursive
# and predates the restore, so it does not cover the package subdirectories (F-2).
# The site library is asked of R (.Library.site) rather than assumed to be
# rocker's /usr/local/lib/R/site-library, and skipped if R reports none.
RUN useradd --create-home --shell /bin/bash --groups staff \${USERNAME} && \\
    chown -R \${USERNAME}:\${USERNAME} /opt/renv && \\
    site="\$(Rscript -e 'cat(.Library.site[1])')" && \\
    if [ -d "\$site" ]; then chown -R \${USERNAME}:\${USERNAME} "\$site"; fi

USER \${USERNAME}
WORKDIR /home/\${USERNAME}/project

CMD ["R", "--quiet"]
EOF

    # Generator-written state record (machine-readable; never hand-edited).
    # zzc status reads this for robust read-back instead of re-parsing the
    # Dockerfile FROM/ARG lines, which is brittle under digest pins and
    # multi-stage builds (toggle plan, Section 4). Shared writer with cmd_init.
    _zzc_write_state "${r_version}" "${base_image}:${r_version}" \
        "${image_digest:-unknown}" "${ppm_snapshot}" "${install_mode}"

    log_success "Generated Dockerfile"
}

#=============================================================================
# DOCKER BUILD WITH CONTENT-ADDRESSABLE CACHING
#=============================================================================
# Images are labeled with a hash of Dockerfile + renv.lock content.
# Before building, we check if an identical image already exists locally.
# If found, we simply tag the existing image with the new project name.
# This avoids redundant builds when multiple projects use identical configs.

# Platform the local build produces, as os/arch. On macOS arm64 hosts the
# build passes --platform explicitly (see build_docker_image); elsewhere
# Docker builds for the host architecture. The cache key must include this:
# the same Dockerfile and renv.lock built for amd64 and for arm64 are
# different images, and reusing one for the other leaves 'make r' (which
# runs --platform $(PLATFORM)) without a matching local image.
#
# ZZCOLLAB_PLATFORM (set by the Makefile when the user passes PLATFORM=...)
# overrides the host-based choice, so 'make docker-build PLATFORM=linux/amd64'
# builds the CI-matching image on an arm64 Mac.
_build_platform() {
    if [[ -n "${ZZCOLLAB_PLATFORM:-}" ]]; then
        echo "$ZZCOLLAB_PLATFORM"
        return 0
    fi
    case "$(uname -m)" in
        arm64)
            if [[ "${BASE_IMAGE##*/}" == "verse" ]]; then
                echo "linux/amd64"
            else
                echo "linux/arm64"
            fi
            ;;
        aarch64) echo "linux/arm64" ;;
        *)       echo "linux/amd64" ;;
    esac
}

# Compute SHA256 hash of Dockerfile and renv.lock combined, plus the
# target platform when given ($1, e.g. linux/arm64). Without a platform
# the hash is the content hash alone.
compute_dockerfile_hash() {
    local platform="${1:-}"
    local hash=""
    if [[ -f "Dockerfile" ]] && [[ -f "renv.lock" ]]; then
        # Combine Dockerfile and renv.lock content for hash
        hash=$( { [[ -n "$platform" ]] && printf 'platform=%s\n' "$platform"
                  cat Dockerfile renv.lock; } | shasum -a 256 | cut -d' ' -f1)
    elif [[ -f "Dockerfile" ]]; then
        hash=$( { [[ -n "$platform" ]] && printf 'platform=%s\n' "$platform"
                  cat Dockerfile; } | shasum -a 256 | cut -d' ' -f1)
    fi
    echo "$hash"
}

# Find existing image with matching Dockerfile hash. When a platform is
# given ($2), an image is accepted only if its os/arch matches, which also
# guards against an image carrying a label it was not built with.
find_cached_image() {
    local target_hash="$1"
    local platform="${2:-}"
    [[ -z "$target_hash" ]] && return 1

    local image_id="" id
    while IFS= read -r id; do
        [[ -z "$id" ]] && continue
        if [[ -n "$platform" ]]; then
            [[ "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' \
                "$id" 2>/dev/null)" == "$platform" ]] || continue
        fi
        image_id="$id"
        break
    done < <(docker images --filter "label=zzcollab.dockerfile.hash=$target_hash" \
        --format '{{.ID}}')

    [[ -n "$image_id" ]] && echo "$image_id"
    # A "no cached image" result is not an error. Without this explicit success,
    # the function returns the exit status of the failed [[ -n ]] test (1), and
    # the caller's `cached_image=$(find_cached_image ...)` trips set -e, aborting
    # the build silently before it ever starts.
    return 0
}

build_docker_image() {
    local project_name="${1:-$(basename "$(pwd)")}"
    local no_cache="${2:-false}"
    local verbose="${3:-false}"

    if ! command -v docker >/dev/null 2>&1; then
        log_error "Docker not installed"
        return 1
    fi

    if ! docker info >/dev/null 2>&1; then
        log_error "Docker daemon not running"
        return 1
    fi

    [[ ! -f "Dockerfile" ]] && { log_error "Dockerfile not found. Run generate_dockerfile first."; return 1; }

    # Compute hash of current Dockerfile + renv.lock + target platform
    local build_platform dockerfile_hash
    build_platform=$(_build_platform)
    dockerfile_hash=$(compute_dockerfile_hash "$build_platform")

    # Skip cache check when --no-cache
    if [[ "$no_cache" == "false" ]] && [[ -n "$dockerfile_hash" ]]; then
        local cached_image
        cached_image=$(find_cached_image "$dockerfile_hash" "$build_platform")

        if [[ -n "$cached_image" ]]; then
            log_success "Found cached $build_platform image with identical configuration"
            docker tag "$cached_image" "$project_name:latest"
            log_success "Tagged as: $project_name:latest"
            log_info "Run: docker run -it --rm -v \$(pwd):/home/analyst/project $project_name"
            return 0
        fi
    fi

    log_info "Building Docker image: $project_name"

    # Assemble docker build flags as an array so multi-token values are passed
    # as distinct, unsplit arguments.
    local build_args=()
    # Build platform: match the Makefile's auto-detected PLATFORM so the image
    # and container run use the same architecture. On arm64 hosts with a
    # multi-arch base (tidyverse, rstudio, r-ver) we build linux/arm64 natively,
    # avoiding QEMU emulation that kills Haskell binaries such as pandoc. For
    # verse (amd64-only; no arm64 image variant) we force linux/amd64 on both
    # arm64 and x86_64 hosts so the build and run always agree.
    # An explicit ZZCOLLAB_PLATFORM (make docker-build PLATFORM=...) takes
    # precedence and is passed through on any host; build_platform already
    # reflects it, so the cache key and the build agree.
    local build_base_name="${BASE_IMAGE##*/}"
    if [[ -n "${ZZCOLLAB_PLATFORM:-}" ]]; then
        if [[ "$build_base_name" == "verse" && "$build_platform" != "linux/amd64" ]]; then
            log_error "rocker/verse publishes linux/amd64 only; cannot build for $build_platform"
            return 1
        fi
        build_args+=(--platform "$build_platform")
        log_info "Building for $build_platform (requested via PLATFORM)"
    elif [[ "$(uname -m)" == "arm64" ]]; then
        build_args+=(--platform "$build_platform")
        if [[ "$build_base_name" == "verse" ]]; then
            log_info "arm64 host + amd64-only base (verse): building for linux/amd64"
        else
            log_info "arm64 host: building for linux/arm64 (native)"
        fi
    fi
    # CI runners build linux/amd64. A native arm64 image can resolve
    # different binaries (BLAS, compiled packages), so results may differ.
    if [[ "$build_platform" == "linux/arm64" ]]; then
        log_warn "Building linux/arm64 (native); CI builds linux/amd64, so results can differ."
        log_warn "For a CI-matching image: make docker-build PLATFORM=linux/amd64"
    fi

    # Build with hash label for future cache lookups
    [[ -n "$dockerfile_hash" ]] && build_args+=(--label "zzcollab.dockerfile.hash=$dockerfile_hash")
    build_args+=(--label "zzcollab.platform=$build_platform")
    build_args+=(--label "org.opencontainers.image.created=$(date -u +%Y-%m-%dT%H:%M:%SZ)")
    [[ "$no_cache" == "true" ]] && build_args+=(--no-cache)

    # Pass a digest of renv.lock as a build-arg so the Dockerfile's restore
    # layer (which declares ARG RENV_LOCK_HASH) is cache-busted whenever the
    # lockfile changes. Without this, BuildKit can reuse a stale restore layer
    # and bake a library that no longer matches renv.lock, producing an image
    # whose contents contradict its content-addressable hash label.
    if [[ -f "renv.lock" ]]; then
        local renv_lock_hash
        renv_lock_hash=$(shasum -a 256 renv.lock | cut -d' ' -f1)
        build_args+=(--build-arg "RENV_LOCK_HASH=$renv_lock_hash")
    fi

    # Container runtime for the local build: docker (BuildKit) or podman, which
    # accepts the same build flags. (Multi-arch team publishing uses docker
    # buildx and stays docker-specific; see the Makefile.)
    [[ -z "${CONFIG_DOCKER_RUNTIME:-}" ]] && load_config 2>/dev/null || true
    local runtime="${CONFIG_DOCKER_RUNTIME:-docker}"
    # Apptainer execs a SIF built from an OCI image, so the local image is still
    # built with docker (the SIF source); 'make sif' then converts it.
    if [[ "$runtime" == "apptainer" ]]; then
        runtime="docker"
        log_info "Apptainer runtime: building the OCI image with docker; run 'make sif' to convert."
    fi
    log_info "Building image with $runtime..."

    local _built=false
    local _log=""
    # --verbose (or VERBOSITY_LEVEL>=2): stream --progress=plain directly; no
    # spinner, full output. VERBOSITY_LEVEL is set by main()'s global pre-scan
    # when the user passes -v/--verbose before the subcommand.
    # Interactive TTY (non-verbose): run build in the background, capture
    # --progress=plain output, and poll the log to show the current layer on a
    # single updating status line.
    # CI / no-TTY: stream the build directly so raw output is preserved.
    if [[ "$verbose" == "true" ]] || [[ "${VERBOSITY_LEVEL:-0}" -ge 2 ]]; then
        log_info "Verbose mode: streaming full build output"
        if [[ "$runtime" == "docker" ]]; then
            DOCKER_BUILDKIT=1 docker build --progress=plain \
                ${build_args[@]+"${build_args[@]}"} -t "$project_name" . \
                && _built=true
        else
            "$runtime" build --progress=plain \
                ${build_args[@]+"${build_args[@]}"} -t "$project_name" . \
                && _built=true
        fi
    elif [[ -t 1 ]]; then
        if mkdir -p .zzcollab 2>/dev/null; then _log=".zzcollab/docker-build.log"; else _log="docker-build.log"; fi
        local _script
        _script=$(mktemp "${TMPDIR:-/tmp}/zzc-build.XXXXXX")
        {
            printf 'cd %q\n' "$PWD"
            [[ "$runtime" == "docker" ]] && printf 'export DOCKER_BUILDKIT=1\n'
            printf '%q build' "$runtime"
            [[ ${#build_args[@]} -gt 0 ]] && printf ' %q' "${build_args[@]}"
            # --progress=plain emits one parseable line per step; the default
            # TTY mode uses ANSI rewrites that are hard to tail-parse.
            printf ' --progress=plain -t %q . > %q 2>&1\n' "$project_name" "$_log"
        } > "$_script"
        : > "$_log"
        bash "$_script" &
        local _build_pid=$!
        local _t0=$SECONDS
        local _cur="initializing…"
        local _spinner_chars='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
        local _si=0
        while kill -0 "$_build_pid" 2>/dev/null; do
            # Named steps: "#N [step/total] WHAT" – most informative.
            # Exclude DONE/CACHED lines: those are completions, not descriptions.
            local _named
            _named=$(grep -oE '\[[0-9]+/[0-9]+\] .+' "$_log" 2>/dev/null \
                     | grep -v '^\[.*\] \(DONE\|CACHED\)' | tail -1)
            if [[ -n "$_named" ]]; then
                _cur="$_named"
            else
                # Fall back to any "#N WORD…" line (FROM, COPY, internal, etc.),
                # stripping the leading "#N " prefix; skip timing/status words.
                local _any
                _any=$(grep -oE '^#[0-9]+ [A-Za-z].+' "$_log" 2>/dev/null \
                       | grep -vE '^#[0-9]+ (DONE|CACHED|ERROR)' \
                       | sed 's/^#[0-9]* //' | tail -1)
                [[ -n "$_any" ]] && _cur="$_any"
            fi
            local _sp="${_spinner_chars:$(( _si % ${#_spinner_chars} )):1}"
            (( _si++ ))
            printf '\r\033[K  %s [%3ds]  %s' "$_sp" "$(( SECONDS - _t0 ))" "${_cur:0:72}"
            sleep 0.3
        done
        printf '\r\033[K'
        wait "$_build_pid" && _built=true
        rm -f "$_script"
    elif [[ "$runtime" == "docker" ]]; then
        DOCKER_BUILDKIT=1 docker build ${build_args[@]+"${build_args[@]}"} -t "$project_name" . && _built=true
    else
        "$runtime" build ${build_args[@]+"${build_args[@]}"} -t "$project_name" . && _built=true
    fi

    if [[ "$_built" == true ]]; then
        log_success "Image '$project_name' built successfully ($runtime)"
        if [[ -n "$_log" ]]; then
            log_info "Build log saved: $_log"
            has_gum && gum_confirm "View the build log?" no && { less "$_log" 2>/dev/null || cat "$_log"; }
        fi
        log_info "Run: $runtime run -it --rm -v \$(pwd):/home/analyst/project $project_name"
    else
        log_error "Image build failed ($runtime)"
        if [[ -n "$_log" && -f "$_log" ]]; then
            log_error "Last 30 lines of the build log:"
            tail -n 30 "$_log" >&2
            log_info "Full log: $_log"
        fi
        return 1
    fi
}

#=============================================================================
# MODULE LOADED
#=============================================================================

