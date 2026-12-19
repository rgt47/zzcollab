# zzcollab maintainer Makefile
#
# Targets for developing the zzcollab R package and CLI in this
# repository. The Makefile that scaffolded projects receive is
# templates/Makefile; nothing here is copied into a workspace.

SHELL := /bin/bash
.SHELLFLAGS := -eu -c
.DEFAULT_GOAL := help

PKG := $(shell sed -n 's/^Package: //p' DESCRIPTION)
VERSION := $(shell sed -n 's/^Version: //p' DESCRIPTION)
TARBALL := $(PKG)_$(VERSION).tar.gz
SH_SOURCES := zzcollab.sh install.sh lib/*.sh modules/*.sh

.PHONY: help document test build check tarball-size shell-test \
	shellcheck site clean

help:
	@echo "Maintainer targets:"
	@echo "  document      - Regenerate man/ and NAMESPACE (roxygen2)"
	@echo "  test          - Run the tinytest suite against load_all()"
	@echo "  build         - Build the source tarball"
	@echo "  check         - R CMD check --as-cran --no-manual on the tarball"
	@echo "  tarball-size  - Report the tarball size (CRAN limit 5 MB)"
	@echo "  shell-test    - Run the CLI shell test suite"
	@echo "  shellcheck    - shellcheck --severity=warning on CLI scripts"
	@echo "  site          - Build the pkgdown site into pkgdown_site/"
	@echo "  clean         - Remove the tarball and check directory"

document:
	Rscript -e "devtools::document()"

# run_test_dir() returns results rather than signalling, so the status
# is derived here; an empty run counts as a failure.
test:
	Rscript -e "pkgload::load_all('.', quiet = TRUE); \
	  r <- tinytest::run_test_dir('inst/tinytest'); print(r); \
	  if (length(r) == 0L || !all(as.logical(r))) quit(status = 1)"

build: document
	R CMD build .

check: build
	R CMD check --as-cran --no-manual $(TARBALL)

tarball-size: build
	@ls -lh $(TARBALL)

shell-test:
	bash tests/shell/run_all_tests.sh

shellcheck:
	shellcheck --severity=warning $(SH_SOURCES)

site:
	Rscript -e "pkgdown::build_site()"

clean:
	rm -rf $(PKG)_*.tar.gz $(PKG).Rcheck
