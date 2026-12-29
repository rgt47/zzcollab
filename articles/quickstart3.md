# Quickstart: Reproducibility Feature Toggles

A zzcollab project is not all-or-nothing. You start with whatever you
have and add reproducibility one piece at a time, in any order, whenever
you are ready. This guide shows you how to turn those pieces on and off.

> **Key terms in this vignette.** New to the reproducibility vocabulary?
> These are the only terms you need here, and each is defined again on
> first use. Full definitions are in
> [`vignette('glossary')`](https://rgt47.github.io/zzcollab/articles/glossary.md).
>
> - **Compendium**: your project folder, holding data, code, and
>   write-up together so the whole thing can be re-run as a unit.
> - **Feature**: an independently switchable capability (a package
>   backend, Docker, continuous integration, data hashing, code-quality
>   checks, unit tests, or cloud launch).
> - **Package backend**: how the project records exact package versions,
>   either `renv`, Nix, or none.
> - **Capture level (L0 to L3)**: how locked-down the project is, from
>   ‘just findable’ (L0) up to ‘rebuilt and verified’ (L3).
> - **Validation feature**: a check (tests, CI, code quality) that
>   confirms the setup without changing the capture level.
> - **Data-integrity hash**: a small checksum file that flags if a raw
>   data file changes later.
> - **Archetype**: the project type you choose at creation (analysis,
>   manuscript, package, simulation, or blog).
> - **Container runtime**: the engine that runs your Docker image,
>   either Docker, Podman, or Apptainer.

## Add your first feature

Suppose you already have a project and you want it to run in a Docker
container (a self-contained, shareable environment) so a colleague gets
the same results. That is one command:

``` bash
zzc add docker
```

That is the whole idea. Each capability is a *feature* you add when you
need it and remove when you do not. To see everything you can toggle at
once, run the interactive wizard:

``` bash
zzc toggle
```

The rest of this guide fills in the menu of features, how to create a
project, how to check where you stand, and (later, once you have toggled
something) how the system works underneath.

## Create a project

`zzc init` scaffolds a new compendium (your project folder) and asks two
questions.

``` bash
mkdir penguins-study && cd penguins-study
zzc init
```

The first question is the **archetype**, the project type, which shapes
the starter layout:

    Project type [analysis/manuscript/book/package/simulation/blog] (default analysis):

- `manuscript` scaffolds `analysis/report/report.Rmd`. `analysis`,
  `book`, and `blog` scaffold `analysis/report/index.qmd`. A `blog` also
  links it as `index.qmd` in the project root.
- `package` and `simulation` do not scaffold a report; `simulation` gets
  a seeded, parallel-ready starter script instead.

The second question is the feature wizard (the same one `zzc toggle`
uses). It recommends a sensible default (renv plus Docker), which you
can accept or untick. To skip all questions and just scaffold the
folder, add `--yes`:

``` bash
# Non-interactive: scaffold only, add features later.
zzc init --yes --archetype package
```

You can also set the archetype as a flag, or as a default for future
projects:

``` bash
zzc init --archetype manuscript
zzc config set archetype simulation   # default for future projects
```

## The features you can toggle

Every project can have any combination of these. None is required to
start.

- **Package backend** (`renv` / Nix / none): records exact package
  versions so installs are repeatable.
- **Docker environment**: runs the project in a container for an
  identical setup across machines.
- **CI workflows**: re-run the checks (and render the report)
  automatically on every push.
- **Data-integrity hashing**: a checksum file (`data-manifest.sha256`)
  that detects if a raw data file changes.
- **Code-quality hooks**: pre-commit checks (styler and lintr) that tidy
  and lint code before each commit. styler and lintr are also baked into
  the Docker image, so `make style` and `make lint` run them
  in-container.
- **Unit tests**: a `tinytest` test scaffold.
- **Cloud launch**: a `.devcontainer` so the project opens in a cloud
  editor or Binder.
- **R language server** (`languageserver`, default on): installs the R
  language server in the Docker image for in-container LSP completion
  and diagnostics. zzcollab assumes no R on the host, so the language
  server runs in the container and a host editor (vim, VS Code) bridges
  its LSP client into it. Opt out with
  `zzc config set languageserver false` for REPL-only workflows.
- **Create remote now** (`auto_github`, default off): when the
  `auto_github` config is on, the init feature wizard pre-ticks a
  ‘create remote now’ checkbox that creates the GitHub remote during
  initialization.

## Add and remove features

### Interactively

`zzc toggle` shows the backend (a single choice) and the feature
checklist, previews the change, and applies it only after you confirm.
Cancelling changes nothing.

``` bash
zzc toggle
```

It opens with the current state and then adapts to the interactive tools
you have installed, preferring the richest one available: with `fzf` it
presents a two-pane selector, with `gum` a tickable list, and with
neither a plain prompt per feature. All three converge on the same
confirmation step.

    Current: backend=renv  docker=on  ci=on  data=off  code-quality=off  tests=on  cloud=on

**Selecting with `fzf`.** The backend appears first as a single-select
list with a live information panel that re-renders as you move the
cursor, so the trade-off of each choice is visible while you decide:

    > renv          Backend: renv (R lockfile)
      nix           Pins:    L1 - exact R package versions
      none          Image:   pinned only when Docker is on
                    Deps:    renv, bundled in the project

Use the arrow keys to move, Enter to choose, or Esc to cancel the
wizard. The features then appear as a checklist, the same panel now
describing the highlighted feature:

    > [x] docker          Docker environment
      [ ] ci              Adds:  Dockerfile + make r / make rstudio
      [ ] data            Pins:  L2 - the full environment, for sharing
      [x] tests           Cost:  image build time and disk
      [x] languageserver  R language server in Docker image (in-container LSP)
      [ ] cloud
      [ ] create-remote   Create the GitHub remote now (auto_github)

Press Tab or Space to tick the highlighted feature on or off; the cursor
holds its place as the box updates. Enter applies your selection, Esc
cancels.

**Selecting with `gum` or plain prompts.** Without `fzf`, an installed
`gum` renders the checklist as a single tickable list. With neither
tool, the wizard asks one question at a time:

    Backend [renv/nix/none] (default: renv): renv
      Docker environment        [on/off] (current: on): on
      CI workflows              [on/off] (current: on): on
      Data integrity hashing    [on/off] (current: off): on
      Code quality (pre-commit) [on/off] (current: off): on
      Unit testing (tinytest)   [on/off] (current: on): on
      R language server (image) [on/off] (current: on): on
      Cloud launch (devcontainer) [on/off] (current: on): on
      Create the GitHub remote now [on/off] (current: off): off

Whichever interface you used, the wizard previews the difference and
applies it only on confirmation; after applying, the new state is
printed:

    Planned changes:
      - data: off -> on
      - code-quality: off -> on

    Apply these changes? [y/N]: y

The wizard also catches a few common mismatches for you:

- Turning on **CI** when there is no report offers to scaffold one. The
  render workflow (`render-report.yml`) is installed only when the
  project has a report: an `.Rmd` or `.qmd` file in `analysis/report/`,
  a `report.Rmd` anywhere under `analysis/`, or an `.Rmd` in
  `analysis/posts/`. Without one, CI gets the package check alone, and
  `zzc status` shows `CI render off (no report)`.
- Choosing **renv** with **Docker** off notes that renv alone reaches
  level L1, while Docker reaches L2 (levels are explained below).
- Choosing the **Nix** backend turns Docker off by default, because Nix
  already pins the environment without a container.

### Non-interactively

Every feature also has a plain command, so scripts and CI never see a
prompt. The bare verb and the `add` / `rm` forms are equivalent:

``` bash
zzc data                 # write data-manifest.sha256
zzc add data             # the same, explicit form
zzc rm data              # remove it

zzc code-quality         # install .pre-commit-config.yaml (styler + lintr)
zzc tests                # scaffold inst/tinytest
zzc cloud                # scaffold .devcontainer
zzc rm cloud
```

`zzc add <feature>` and `zzc rm <feature>` accept `docker`, `renv`,
`nix`, `data`, `code-quality`, `tests`, `languageserver`, `cloud`,
`cicd`, and `github`. Per-feature flags pass through, for example
`zzc add docker --base-image rocker/verse`.

## See where you stand: `zzc status`

`zzc status` is read-only. It prints your defaults for new projects and
the current project’s state, tagging each feature as either *capture*
(pins the environment) or *validation* (only checks it).

``` bash
zzc status
```

Example `zzc status` output

    GLOBAL  ~/.zzcollab/config.yaml   (defaults for new projects)
      profile        analysis
      registry       ghcr
      dockerhub      (unset)
      runtime        docker

    LOCAL   /path/to/penguins-study   (level: L2, verified: no)
      archetype      analysis
      backend        renv  (capture)
      environment    docker on  (capture)   base: rocker/tidyverse:4.6.0@sha256:a95c...   install: renv
      CI check       on   (validation)   r-package.yml
      CI render      on   (validation)   render-report.yml
      unit tests     on   (validation)   inst/tinytest/
      code quality   off  (validation)   .pre-commit-config.yaml
      data hash      off  (capture)      data-manifest.sha256
      cloud          devcontainer on  binder off
      git            on

    Levels: L0 locatable, L1 pinned packages, L2 pinned environment, L3 verified.
    verified: no  (run 'zzc verify' for coherence, 'zzc verify --full' for L3)

## How locked-down is your project? Capture levels

As you add capture features, the project climbs a four-step scale. You
do not have to aim for the top; pick the level that fits the work.

| Level | Meaning                                            |
|-------|----------------------------------------------------|
| L0    | Locatable: a valid compendium, packages not pinned |
| L1    | Packages pinned (a backend present)                |
| L2    | Environment pinned (a container or Nix)            |
| L3    | Verified: rebuilt and re-run, matching a baseline  |

Only the **capture** features (the backend and the Docker environment)
move the level. The **validation** features (tests, CI, code quality)
check your work but never change the level.

## How it works: two ideas

You can use everything above without reading this section. When you are
curious why toggling is so simple, it rests on two ideas.

- **The artifact is the state.** A feature is on exactly when its
  primary file is present (`renv.lock`, `Dockerfile`, `flake.nix`,
  `data-manifest.sha256`, and so on). The generated files adapt to
  whatever they find, so toggling a feature means creating or removing
  one file, not editing scattered configuration.
- **Capture versus validation.** Capture features pin the computational
  environment and set the reproducibility level; validation features
  only check the result.

The facts behind `zzc status` come from a generated `.zzcollab-state`
record (the base image, its digest, the install mode, the archetype), so
`status` never has to re-parse the `Dockerfile`.

## Choosing a package backend: renv, Nix, or none

The backend is a single choice, not a checklist item. Switching backends
removes the old file before writing the new one, so `renv.lock` and
`flake.nix` never coexist.

``` bash
zzc renv                 # renv.lock (the default backend)
zzc rm renv              # drop to a DESCRIPTION-only project (L0/L1)

zzc nix                  # flake.nix pinned to a nixpkgs revision (L2)
zzc rm nix
```

With a `Dockerfile` present, switching the backend regenerates the
`Dockerfile` in the matching install mode (restore from `renv.lock`, or
install from `DESCRIPTION` via `pak`), reusing the base image and R
version remembered in `.zzcollab-state`, so no question is re-asked. The
Nix backend wires through the same way: `make r` enters `nix develop`,
host R targets run via `nix develop -c`, and CI installs Nix and runs in
`nix develop`.

## Choosing a container runtime: Docker, Podman, or Apptainer

The runtime is the engine that runs the same image; you set it once in
configuration and the `Makefile` reads it (overridable per call):

``` bash
zzc config set docker-runtime podman      # daemonless, drop-in for `make r`
make r                                     # runs via podman

zzc config set docker-runtime apptainer   # HPC: exec a SIF
make sif                                   # build env.sif from the image
make CONTAINER_RUNTIME=apptainer r         # apptainer shell env.sif
```

Multi-architecture team publishing uses Docker `buildx` and stays
Docker-specific; the local build and run honor the configured runtime.

## Verify your setup: `zzc verify`

Where `status` shows the level you have declared, `verify` confirms it.
The coherence tier needs no build: it checks that the files agree with
`.zzcollab-state` (no backend conflict, install mode matches `renv.lock`
presence, base image matches, R versions agree, data matches
`data-manifest.sha256`).

``` bash
zzc verify
```

Example `zzc verify` output

    VERIFY  /path/to/penguins-study

    Coherence
      [ ok ] backend unambiguous (renv)
      [ ok ] state record present (.zzcollab-state)
      [ ok ] install mode (renv) consistent with renv.lock presence
      [ ok ] Dockerfile copies renv.lock and renv.lock exists
      [ ok ] Dockerfile base image matches state (rocker/tidyverse)
      [ ok ] renv.lock is valid JSON with a Packages section
      [ ok ] R version consistent across sources (4.6.0)
      [ ok ] raw data matches data-manifest.sha256

    verify: coherence passed (0 warnings, 1 skipped)
      Run 'zzc verify --full' to rebuild and reach L3 (verified).

The reproduction tier rebuilds the image and runs the test suite inside
it. Only this earns L3; on success it stamps `verified` into
`.zzcollab-state`, and any later regeneration drops the stamp so a
changed environment reverts to unverified automatically.

``` bash
zzc verify --full
```

## Defaults for new projects: `zzc toggle --global`

The same wizard, run with `--global`, edits the feature defaults in
`~/.zzcollab/config.yaml` instead of a project. New projects then start
from those defaults.

``` bash
zzc toggle --global      # e.g. default Docker off for new projects
```

## Update an older project: `zzc doctor`

`zzc doctor` understands toggles: `renv.lock` and `Dockerfile` are
reported as on/off features, not required files, so a lower-level
project is not flagged as broken. For a compendium created before the
state record existed, `doctor --fix` back-fills `.zzcollab-state` from
the files present, without touching any primary file.

``` bash
zzc doctor          # report
zzc doctor --fix    # refresh stamps and back-fill the state record
```

## Reference: moving around the option space

The features form a small state space. The two capture axes, **backend**
(`none` / `renv` / `nix`) and **environment** (Docker off / on), set the
level; the validation features and the runtime are independent of it.
This section is a reference for moving between configurations; skip it
until you need it.

### Climbing the levels (L0 to L2)

``` bash
zzc init --yes --archetype analysis   # L0: scaffold only, nothing pinned
zzc renv                              # L1: packages pinned (renv.lock)
zzc docker --profile analysis         # L2: environment pinned (Dockerfile)
```

| After    | backend | docker | level |
|----------|---------|--------|-------|
| `init`   | none    | off    | L0    |
| `renv`   | renv    | off    | L1    |
| `docker` | renv    | on     | L2    |

The backend-environment grid and how to move between cells:

| backend \\ docker | off        | on                       |
|-------------------|------------|--------------------------|
| none              | L0         | L2 (DESCRIPTION install) |
| renv              | L1         | L2 (renv restore)        |
| nix               | L2 (flake) | L2 (+ container)         |

### Switching the backend

The backend is single-select, so a switch removes the old file before
writing the new one; `renv.lock` and `flake.nix` never coexist.

``` bash
# renv -> Nix (drops renv.lock, writes flake.nix; still L2 via the flake)
zzc rm renv
zzc nix

# Nix -> none (drops flake.nix; L0 unless Docker is on)
zzc rm nix

# none -> renv
zzc renv
```

With a `Dockerfile` present, each switch regenerates it in the matching
install mode and reuses the remembered base image, so the environment is
preserved across the change.

### Switching the container runtime

The runtime is a parameter over the same image, not a capture change, so
the level is untouched:

``` bash
zzc config set docker-runtime podman      # make r / build now use podman
zzc config set docker-runtime apptainer   # HPC
make sif                                   # build env.sif for apptainer
zzc config set docker-runtime docker       # back to the default
```

### Toggling validation features

These flip independently and never move the level:

``` bash
zzc tests          ; zzc rm tests           # inst/tinytest
zzc code-quality   ; zzc rm code-quality    # .pre-commit-config.yaml
zzc data           ; zzc rm data            # data-manifest.sha256
zzc rm cicd        ; zzc add cicd           # the CI workflows
zzc cloud          ; zzc rm cloud           # .devcontainer
```

After each, `zzc status` shows the feature flip while the `level:` field
holds steady.

### Dependency-validation strictness and auto-fix

The dependency check (`zzc validate`, also run by `make check-renv`)
enforces that every package used in code is declared in `DESCRIPTION`
and pinned in `renv.lock`. Before a commit, `make snapshot` grows the
manifest from the image: in the container it runs
[`renv::hydrate()`](https://rstudio.github.io/renv/reference/hydrate.html),
then `renv::snapshot(prompt = FALSE)`, then
`zzrenvcheck::check_packages(auto_fix = TRUE, strict = TRUE)`. The
R-package CI workflow re-runs the same check in a step named ‘Validate
dependency manifest (renv.lock + DESCRIPTION)’, failing the build when
code references a package that is not declared in `DESCRIPTION` or not
locked in `renv.lock`.

Two knobs ride the same toggle checklist, but they are configuration
rather than files:

- **strict** also scans `tests/` and `vignettes/` for package use
  (default on).
- **auto-fix** repairs `DESCRIPTION` in place when a used package is
  missing (default off).

Because they are configuration, the toggle persists them rather than
creating or deleting a file: project-local in `zzc toggle`, user-level
in `zzc toggle --global`. Set them without the wizard, or override per
run:

``` bash
zzc config set validate-strict false          # persist (user-level)
zzc config set-local validate-fix true        # persist (this project only)
zzc validate --no-strict                       # override for one run
zzc validate --fix                             # override for one run
```

Neither knob moves the reproducibility level; both only affect how the
dependency check behaves.

### Downgrades and re-adds

Removing a capture feature lowers the level and the generated files
follow; re-adding restores the prior configuration without re-asking:

``` bash
zzc rm docker      # L2 -> L1; the render workflow falls back to a host render
zzc status         # environment off; base image no longer shown
zzc docker         # re-add: reuses the remembered base image + R version
zzc status         # back to L2, same base as before
```

### A round trip that ends where it began

Toggling a feature off and on returns the compendium to its starting
state, and `verify` confirms coherence at each end:

``` bash
zzc verify                 # coherence passes (renv mode)
zzc rm renv                # Dockerfile flips to DESCRIPTION-install mode
zzc verify                 # coherence still passes (description mode)
zzc renv                   # Dockerfile flips back to renv-restore mode
zzc verify                 # coherence passes again, identical to the start
```

## A complete walkthrough

``` bash
# 1. Create a manuscript compendium (renv + Docker is the recommended default).
mkdir alloc-survival && cd alloc-survival
zzc init --yes --archetype manuscript
zzc renv
zzc docker --profile analysis

# 2. Add data integrity and code quality; confirm the state.
echo "id,arm,time,event" > analysis/data/raw_data/trial.csv
zzc data
zzc code-quality
zzc status

# 3. Build and confirm coherence, then the full reproduction.
make docker-build
zzc verify
zzc verify --full        # rebuild + test -> L3, stamps the state record

# 4. Later: switch to the Nix backend for the same project.
zzc rm renv
zzc nix
zzc status               # backend nix, environment still L2
```

## See also

- [`vignette("quickstart1")`](https://rgt47.github.io/zzcollab/articles/quickstart1.md)
  and
  [`vignette("quickstart2")`](https://rgt47.github.io/zzcollab/articles/quickstart2.md)
  for the collaborative analysis workflow.
- [`vignette("reproducibility-layers")`](https://rgt47.github.io/zzcollab/articles/reproducibility-layers.md)
  for the capture/validation model in depth.
- [`vignette("configuration")`](https://rgt47.github.io/zzcollab/articles/configuration.md)
  for the full set of configuration keys.
