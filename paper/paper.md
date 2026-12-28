---
title: >-
  zzcollab: A command-line framework for Docker-first research
  compendia in R
tags:
  - R
  - reproducible research
  - research compendium
  - Docker
  - renv
  - containers
authors:
  - name: Ronald G. Thomas
    orcid: 0000-0003-1686-4965
    affiliation: 1
# Author: confirm the affiliation string below and add a 'ror' field
# for the institution if desired; no ROR identifier was verified.
# The manuscript gives the shorter form 'Wertheim School of Public
# Health, UCSD'.
affiliations:
  - name: >-
      Herbert Wertheim School of Public Health and Human Longevity
      Science, University of California San Diego, United States
    index: 1
date: 20 December 2026
bibliography: paper.bib
---

<!-- Created 2026-12-20 10:10 PST. -->

<!-- Author: the software version and the archive DOI are added after
review, per the JOSS process. No version number is stated in this
paper on purpose: DESCRIPTION, CITATION.cff, and the GitHub Releases
currently disagree, and they should be reconciled before submission. -->

# Summary

A research compendium gathers the data, code, and text of a study into
one structured project so that another person can rerun the analysis
and obtain the reported results. Marwick, Boettiger, and Mullen
[-@marwick2018] proposed that an R package is a natural container for
such a compendium, and their `rrtools` package [@rrtools] creates
the corresponding directory layout. `zzcollab` is a command-line
framework that scaffolds and maintains research compendia in this
`rrtools` tradition, with a container image as the default
computational environment. A single command creates a project with an
R-package skeleton, an `analysis/` directory for data, scripts,
figures, and the manuscript, a Dockerfile built on a `rocker` image,
an `renv` lockfile, a project `.Rprofile`, and a generated
Makefile. Further features, including continuous-integration (CI)
workflows, can be selected during interactive setup or added afterward with
`zzc add`. Other commands add or remove
individual features, report the reproducibility level the project has
reached, and check that the project files remain consistent with one
another as a team works on them.

# Statement of need

The R ecosystem provides mature components for each layer of
computational reproducibility. `rrtools` supplies the compendium
structure; `renv` [@ushey2020] records exact package versions in a
lockfile; the `rocker` images [@boettiger2017; @nust2020rockerverse] fix
the operating system, R version, and system libraries; and hosted CI can
rebuild and test a project on every change. Guidance on combining these
pieces exists [@wilson2017; @nust2020], but the combination itself is
left to each investigator. In practice the pieces drift apart. A package
is installed interactively and never recorded in the lockfile, a base
image tag is rebuilt upstream with different contents, or one
collaborator's `DESCRIPTION` no longer lists what the analysis code
loads. Such drift is usually discovered only when a reviewer or a new
team member fails to rebuild the project.

`zzcollab` addresses this integration gap. It is intended for
statisticians and data scientists who already use R and Git, who
want a containerized environment without writing Dockerfiles by hand,
and who work alone or in small teams on analyses, manuscripts,
simulation studies, books, packages, or blogs.

# State of the field

Several tools address parts of this problem. `rrtools` creates the
compendium layout and leaves the environment to the user.
`containerit` [@nust2019] infers a Dockerfile from a running R
session after the fact. `workflowr` [@blischak2019] and WORCS
[@vanlissa2021] emphasize version control, rendered output, and
open-science checklists, and deliberately do not require containers.
`targets` [@landau2021targets] determines which pipeline steps must
be rerun, a question complementary to the environment in which they
run; a `targets` pipeline can be placed inside a `zzcollab`
compendium. The workflow described by @peikert2021 and
@peikert2021b combines R Markdown, Git, Make, and Docker, and is
accompanied by their `repro` package; it is the closest in intent
to `zzcollab`. `rang` [@chan2023] reconstructs historical R
environments retrospectively, and `rix` [@rodrigues2024rix] builds
R environments with Nix [@dolstra2004].

`zzcollab` differs from these tools in emphasis rather than in kind. It
treats five artifacts (the Dockerfile, `renv.lock`, the `.Rprofile`, the
source code, and the data) as a managed set, which it calls the five
pillars. It separates features that capture state (a package backend and
a computational environment) from features that only validate it (CI, a
dependency gate, and a rebuild-and-test command). It summarizes the
result as a four-level ladder reported by `zzc status`: L0, locatable
source only; L1, pinned packages; L2, a pinned environment; and L3,
verified by a rebuild whose outputs match committed baseline values. Its
dependency check, delegated to the companion package `zzrenvcheck`,
tests that packages used in code are declared in `DESCRIPTION` where
required and recorded in `renv.lock`; each half of this check has prior
art, for example in `attachment` [@attachment] and in `renv` itself.
Finally, it describes a two-layer team model in which, by convention,
the computational environment is chosen once by the project lead and the
package set grows by union as members add packages.

# Software design

`zzcollab` is a Bash command-line program, `zzcollab.sh`, installed
with the short alias `zzc`. Its functions are split into modules
(for example configuration, Docker generation, status reporting,
verification, and diagnostics) under `modules/`, with shared
constants and utilities under `lib/`. Generated files come from
versioned templates under `templates/`, and `zzc doctor` and
`zzc update` compare a project's files with the current templates
and regenerate them on request. A small companion R package offers
an interface to selected operations from within R.

A project is defined along several independent choices:

- A *profile* selects the base image: `minimal` (`rocker/r-ver`),
  `tidyverse` (`rocker/tidyverse`), `rstudio` (`rocker/rstudio`),
  or `publishing` (`rocker/verse`, which adds LaTeX for manuscript
  rendering).
- An *archetype* selects the scaffolding and render workflow:
  `analysis`, `manuscript`, `book`, `package`, `simulation`, or
  `blog`.
- A *package backend* records dependencies with `renv`, with a Nix
  flake, or with `DESCRIPTION` alone. `renv` and Nix are mutually
  exclusive.
- A *container runtime* is Docker or Podman. Apptainer [@kurtzer2017]
  is supported for execution by converting the image built with
  Docker into a SIF file.

Generated Dockerfiles pin the base image by its content digest rather
than by its mutable tag, and generation stops with an error if the
digest cannot be resolved, unless the user explicitly passes
`--allow-unpinned`. The generated Makefile is the day-to-day interface:
`make r` opens an R session inside the container, and `make docker-test`
and `make docker-render` run the tests and render the report in the same
image. When a `make r` container session
ends, `zzrenvcheck` repairs `DESCRIPTION` and `renv.lock` to match
the packages the code uses. The `make check-renv` gate, intended to
be run before each commit, performs the same analysis without editing
any file and fails when the code, `DESCRIPTION`, and `renv.lock`
disagree. `zzc verify` checks the coherence of the project
files, including the digest pin. `zzc verify --full` rebuilds the image
and runs the test suite inside it, and records level L3 only when at
least one baseline test (`inst/tinytest/test-baseline*.R`) compares
current outputs with committed values; otherwise the project remains at
L2. Shared team images are pushed to and pulled from a registry by
digest.

The framework is tested by a shell test suite under `tests/shell/`
that covers the command-line interface, configuration, project
scaffolding, Dockerfile generation, and combinations of capture
features, together with
`tinytest` tests for the R package. GitHub Actions runs the shell
tests, ShellCheck, and `R CMD check` on pushes and pull requests. Generated
projects receive GitHub Actions workflows or, when GitLab is the
configured forge, a `.gitlab-ci.yml`.

# Research impact statement

`zzcollab` is used to build and maintain the author's own research
projects, a portfolio of roughly 35 research compendia. A long-form
manuscript describing the design rationale in detail is in preparation
for *The American Statistician*. No independent external adoption is
claimed at this time. The software is distributed under the GPL (version
3 or later) at <https://github.com/rgt47/zzcollab>, with a user guide,
tutorial vignettes, and example tutorials.

# AI usage disclosure

<!-- Author: confirm or edit this disclosure. Only the author can
attest to how generative AI was used and to the review performed. -->

Generative AI tools, specifically Anthropic's Claude used through
Claude Code, assisted with code development, test maintenance, and
drafting this paper. The author reviewed all AI-assisted output and
takes full responsibility for the content of the software and of this
paper.

# Acknowledgements

The author thanks the developers of `rrtools`, `renv`, and the
`rocker` project, whose work this framework composes. This work
received no specific funding.

<!-- Author: confirm the funding statement; it is copied from the
Funding section of the long-form manuscript. -->

# References
