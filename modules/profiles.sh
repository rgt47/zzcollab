#!/bin/bash
set -euo pipefail
##############################################################################
# ZZCOLLAB PROFILES MODULE
##############################################################################
#
# PURPOSE: R package to system dependency mapping
#          Used by docker.sh to derive system deps
#
# SOURCE: Mappings derived from rstudio/r-system-requirements
#         https://github.com/rstudio/r-system-requirements
#         (The authoritative database used by pak and rhub2)
#
# PLATFORM: Debian/Ubuntu packages (for rocker-based Docker images)
#
# LAST UPDATED: 2025-12-28
#
# DEPENDENCIES: core.sh (logging)
##############################################################################


#=============================================================================
# R PACKAGE → SYSTEM DEPENDENCY MAPPING
#=============================================================================
# Maps R packages to required system libraries for compilation (Debian/Ubuntu)
#
# Source: https://github.com/rstudio/r-system-requirements/tree/main/rules
# Format: package_name → "build_dep1 build_dep2 ..."

get_package_build_deps() {
    local package="$1"
    case "$package" in
        #---------------------------------------------------------------------
        # GEOSPATIAL (gdal, geos, proj rules)
        #---------------------------------------------------------------------
        sf|terra|rgdal|vapour|gdalcubes)
            echo "libgdal-dev gdal-bin libgeos-dev libproj-dev" ;;
        raster|stars|exactextractr)
            echo "libgdal-dev libgeos-dev libproj-dev" ;;
        sp|proj4|s2|wk)
            echo "libproj-dev" ;;
        rgeos|geos)
            echo "libgeos-dev" ;;
        units|udunits2)
            echo "libudunits2-dev" ;;
        lwgeom)
            echo "libgdal-dev libgeos-dev libproj-dev liblwgeom-dev" ;;

        #---------------------------------------------------------------------
        # GRAPHICS (cairo, freetype, imagemagick rules)
        #---------------------------------------------------------------------
        ragg)
            echo "libfreetype6-dev libpng-dev libtiff-dev libjpeg-dev" ;;
        gdtools|svglite)
            echo "libcairo2-dev libfreetype6-dev" ;;
        Cairo)
            echo "libcairo2-dev libxt-dev" ;;
        systemfonts|textshaping)
            echo "libfontconfig1-dev libfreetype6-dev" ;;
        magick)
            echo "libmagick++-dev" ;;
        pdftools|qpdf)
            echo "libpoppler-cpp-dev" ;;
        rsvg)
            echo "librsvg2-dev" ;;
        opencv)
            echo "libopencv-dev" ;;

        #---------------------------------------------------------------------
        # DATA FORMATS (xml2, json, hdf5, netcdf rules)
        #---------------------------------------------------------------------
        xml2)
            echo "libxml2-dev" ;;
        xslt|XML)
            echo "libxml2-dev libxslt1-dev" ;;
        jqr)
            echo "libjq-dev" ;;
        jsonlite|rapidjsonr)
            echo "" ;;  # header-only
        hdf5r|rhdf5|Rhdf5lib)
            echo "libhdf5-dev" ;;
        ncdf4|RNetCDF|tidync)
            echo "libnetcdf-dev" ;;
        fst)
            echo "libzstd-dev liblz4-dev" ;;
        arrow)
            echo "libcurl4-openssl-dev libssl-dev" ;;

        #---------------------------------------------------------------------
        # DATABASES (postgresql, mysql, sqlite, odbc rules)
        #---------------------------------------------------------------------
        RPostgres|RPostgreSQL|rpostgis)
            echo "libpq-dev" ;;
        RMySQL|RMariaDB)
            echo "libmariadb-dev" ;;
        RSQLite|duckdb)
            echo "libsqlite3-dev" ;;
        odbc|RODBC)
            echo "unixodbc-dev" ;;
        mongolite)
            echo "libssl-dev libsasl2-dev" ;;
        redux|RcppRedis)
            echo "libhiredis-dev" ;;

        #---------------------------------------------------------------------
        # NETWORK/WEB (curl, ssl, ssh, git rules)
        #---------------------------------------------------------------------
        curl|httr|httr2|crul)
            echo "libcurl4-openssl-dev" ;;
        openssl)
            echo "libssl-dev" ;;
        sodium|cyphr)
            echo "libsodium-dev" ;;
        ssh)
            echo "libssh-dev" ;;
        git2r|gert)
            echo "libgit2-dev" ;;
        websocket)
            echo "libssl-dev" ;;
        V8)
            echo "libv8-dev" ;;
        protolite|RProtoBuf)
            echo "libprotobuf-dev protobuf-compiler" ;;

        #---------------------------------------------------------------------
        # SCIENTIFIC COMPUTING (gsl, fftw, nlopt rules)
        #---------------------------------------------------------------------
        gsl|RcppGSL)
            echo "libgsl-dev" ;;
        nloptr)
            echo "libnlopt-dev" ;;
        fftw|fftwtools|rgl)
            echo "libfftw3-dev" ;;
        igraph)
            echo "libglpk-dev libxml2-dev" ;;
        Rmpfr|gmp)
            echo "libmpfr-dev" ;;
        Rglpk|ROI.plugin.glpk)
            echo "libglpk-dev" ;;
        Rsymphony|ROI.plugin.symphony)
            echo "coinor-libsymphony-dev" ;;
        Rclp|ROI.plugin.clp)
            echo "coinor-libclp-dev" ;;
        lpSolve|lpSolveAPI)
            echo "" ;;  # bundled
        quadprog|osqp)
            echo "" ;;  # bundled

        #---------------------------------------------------------------------
        # LINEAR ALGEBRA (lapack, blas, eigen rules)
        #---------------------------------------------------------------------
        Matrix|RcppArmadillo)
            echo "liblapack-dev libblas-dev" ;;
        RcppEigen)
            echo "" ;;  # header-only
        RSpectra|irlba)
            echo "liblapack-dev" ;;

        #---------------------------------------------------------------------
        # BIOCONDUCTOR COMMON (htslib, samtools rules)
        #---------------------------------------------------------------------
        Rhtslib|Rsamtools|VariantAnnotation)
            echo "libbz2-dev liblzma-dev libcurl4-openssl-dev" ;;
        zlibbioc|Rcompression)
            echo "zlib1g-dev" ;;
        mzR|Spectra)
            echo "libnetcdf-dev" ;;
        Biostrings|XVector)
            echo "zlib1g-dev" ;;

        #---------------------------------------------------------------------
        # TEXT PROCESSING (icu, hunspell rules)
        #---------------------------------------------------------------------
        stringi)
            echo "libicu-dev" ;;
        hunspell)
            echo "libhunspell-dev" ;;
        tesseract)
            echo "libtesseract-dev libleptonica-dev" ;;
        antiword)
            echo "antiword" ;;

        #---------------------------------------------------------------------
        # COMPRESSION/ARCHIVE (archive, lzma rules)
        #---------------------------------------------------------------------
        archive)
            echo "libarchive-dev" ;;
        bz2)
            echo "libbz2-dev" ;;
        R.utils)
            echo "" ;;  # no special deps

        #---------------------------------------------------------------------
        # AUDIO/VIDEO (av, audio rules)
        #---------------------------------------------------------------------
        av)
            echo "libavfilter-dev" ;;
        audio|tuneR)
            echo "portaudio19-dev" ;;

        #---------------------------------------------------------------------
        # JAVA (rJava rule)
        #---------------------------------------------------------------------
        rJava|RJDBC|xlsx|XLConnect)
            echo "default-jdk" ;;

        #---------------------------------------------------------------------
        # AUTHENTICATION/SECURITY (sasl, gpg rules)
        #---------------------------------------------------------------------
        gpg|gpgr)
            echo "libgpgme-dev" ;;
        secret)
            echo "libsecret-1-dev" ;;
        keyring)
            echo "libsecret-1-dev" ;;

        #---------------------------------------------------------------------
        # IMAGE PROCESSING (png, jpeg, tiff rules)
        #---------------------------------------------------------------------
        png)
            echo "libpng-dev" ;;
        jpeg)
            echo "libjpeg-dev" ;;
        tiff)
            echo "libtiff-dev" ;;
        webp)
            echo "libwebp-dev" ;;

        #---------------------------------------------------------------------
        # MISC SCIENTIFIC (jags, gmp, mpfr rules)
        #---------------------------------------------------------------------
        rjags|R2jags)
            echo "jags" ;;
        BH|StanHeaders)
            echo "" ;;  # header-only
        rstan|rstanarm)
            echo "" ;;  # uses bundled stan

        #---------------------------------------------------------------------
        # SYSTEM UTILITIES
        #---------------------------------------------------------------------
        ps|processx|callr)
            echo "" ;;  # no special deps
        sys|unix)
            echo "" ;;  # no special deps
        fs)
            echo "" ;;  # no special deps

        #---------------------------------------------------------------------
        # DEFAULT: no special deps required
        #---------------------------------------------------------------------
        *)
            echo "" ;;
    esac
}

#=============================================================================
# PROFILE CONFIGURATION
#=============================================================================
# Profile lookup from bundles.yaml

# resolve_base_arg VALUE
# Resolve a user-typed --base value to an untagged image name on stdout. A
# shortcut (minimal, tidyverse, rstudio) resolves through bundles.yaml; any
# other value is an image reference; an official image is written
# library/NAME, because a bare unknown name is more often a typo. With a
# second argument (permissive, used by --base-image) a bare name is taken as
# an image. A tag is dropped with a warning,
# because zzcollab tags the base with the project's R version; a digest is
# rejected, because zzcollab resolves and pins the digest itself.
resolve_base_arg() {
    local value="${1:-}" permissive="${2:-}"
    if [[ -z "$value" ]]; then
        log_error "--base requires an image or one of: ${ZZCOLLAB_BASE_SHORTCUTS// /, }"
        return 1
    fi
    if [[ "$value" == publishing ]]; then
        _publishing_removed_error
        return 1
    fi
    if is_base_shortcut "$value"; then
        get_profile_base_image "$value"
        return $?
    fi
    if is_project_type "$value"; then
        log_error "'$value' is a project type, not a base image; use --type $value"
        return 1
    fi
    # A bare name that is not a shortcut is most likely a typo (tidyvrse).
    # --base asks for the explicit library/NAME form of an official image;
    # --base-image (permissive) takes the bare name as given.
    if [[ -z "$permissive" && "$value" != */* && "$value" != *:* ]]; then
        log_error "Unknown base '$value' (shortcuts: ${ZZCOLLAB_BASE_SHORTCUTS// /, })"
        echo "  For a Docker Hub official image, use library/$value" >&2
        return 1
    fi
    if [[ "$value" == *@* ]]; then
        log_error "--base takes an image name without a digest (got '$value'); zzcollab resolves and pins the digest itself"
        return 1
    fi
    validate_base_image "$value" || return 1
    local stripped
    stripped=$(strip_image_tag "$value")
    if [[ "$stripped" != "$value" ]]; then
        log_warn "Ignoring the tag in '$value': zzcollab tags the base with the project's R version (zzc config set r-version X.Y.Z)"
    fi
    echo "$stripped"
}

# get_profile_base_image NAME
# Resolve a configured base to an image. NAME is a shortcut from bundles.yaml
# or, since 'base' may hold an image reference, an image (returned untagged).
get_profile_base_image() {
    local profile="$1"
    if [[ "$profile" == */* ]]; then
        strip_image_tag "$profile"
        return 0
    fi
    # Deprecated alias: the 'analysis' profile was renamed to 'tidyverse' to
    # avoid colliding with the 'analysis' research archetype. Accept the old
    # name so existing configs and scripts keep resolving to rocker/tidyverse.
    [[ "$profile" == "analysis" ]] && profile="tidyverse"
    local default_base="${ZZCOLLAB_DEFAULT_BASE_IMAGE:-rocker/tidyverse}"
    if [[ "$profile" == "publishing" ]]; then
        log_warn "The 'publishing' base was removed; using $default_base (PDF comes from the project type or pdf: true). Set another with: zzc config set-local base NAME"
        echo "$default_base"
        return 0
    fi
    local bundles_file="${ZZCOLLAB_TEMPLATES_DIR:-$HOME/.zzcollab/templates}/bundles.yaml"

    if [[ ! -f "$bundles_file" ]]; then
        log_warn "Profile definitions not found ($bundles_file); using $default_base"
        echo "$default_base"
        return 0
    fi

    local result=""
    if command -v yq >/dev/null 2>&1; then
        # Pass the profile to yq as data (env(profile)) rather than splicing
        # it into the query string, so an arbitrary profile name cannot
        # inject yq expression syntax.
        result=$(profile="$profile" yq eval '.profiles[env(profile)].base_image // ""' "$bundles_file" 2>/dev/null)
    else
        # Without yq, read base_image from the profiles section directly.
        # bundles.yaml is maintained here in block style, which this
        # line-based reader relies on; the profile is compared as a string.
        result=$(awk -v want="$profile" '
            /^profiles:/ { in_profiles = 1; next }
            in_profiles && /^[^ #]/ { in_profiles = 0 }
            !in_profiles { next }
            /^  [^ #][^:]*:[ ]*$/ {
                name = $0; sub(/^  /, "", name); sub(/:[ ]*$/, "", name)
                current = name; next
            }
            current == want && /^    base_image:/ {
                value = $0; sub(/^    base_image:[ ]*/, "", value)
                gsub(/["\047]/, "", value); print value; exit
            }' "$bundles_file")
    fi

    if [[ -n "$result" && "$result" != "null" ]]; then
        echo "$result"
    else
        log_warn "Unknown profile '$profile', using $default_base"
        echo "$default_base"
    fi
}

#=============================================================================
# LIST FUNCTIONS (for cmd_list)
#=============================================================================

# Render a section of bundles.yaml as a list. The yq projection emits
# tab-separated columns; the printf format must have exactly as many
# specifiers as the projection emits columns (read -ra splits on tab only,
# preserving spaces within a field).
_list_yaml_section() {
    local yq_expr="$1" fmt="$2" header="$3" footer="$4"
    local bundles_file="${ZZCOLLAB_TEMPLATES_DIR:-$HOME/.zzcollab/templates}/bundles.yaml"

    command -v yq >/dev/null 2>&1 || { log_error "yq required but not found"; return 1; }
    if [[ ! -f "$bundles_file" ]]; then
        log_error "bundles.yaml not found at $bundles_file"
        return 1
    fi

    echo "$header"
    echo ""
    local fields
    yq eval "$yq_expr" "$bundles_file" | while IFS=$'\t' read -ra fields; do
        # shellcheck disable=SC2059
        printf "$fmt\n" "${fields[@]}"
    done
    echo ""
    echo "$footer"
}

list_profiles() {
    _list_yaml_section \
        '.profiles | to_entries | .[] | .key + "\t" + .value.base_image + "\t" + .value.description + "\t" + .value.size' \
        '  %-12s %-20s %s (%s)' \
        'Available profiles:' \
        'Usage: zzcollab init -r <profile>'
}

list_library_bundles() {
    _list_yaml_section \
        '.library_bundles | to_entries | .[] | .key + "\t" + .value.description' \
        '  %-12s %s' \
        'System library bundles (components of profiles in bundles.yaml):' \
        'Note: System deps are auto-derived from R packages in renv.lock.
Libraries are selected by profile (zzc <profile> or --profile).'
}

list_package_bundles() {
    _list_yaml_section \
        '.package_bundles | to_entries | .[] | .key + "\t" + .value.description' \
        '  %-12s %s' \
        'R package bundles (components of profiles in bundles.yaml):' \
        'Note: Packages are managed via renv.lock. Add packages with
install.packages() inside the container.'
}
