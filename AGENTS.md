# AGENTS.md

## Purpose
- Use this file for operational onboarding to the `wp-runtime` repository.
- Base decisions on the project code and configuration. For specific details, see the files referenced here.

## Project overview
- This repository maintains the Bash-based `wpr` CLI for starting local WordPress development environments with Docker.
- The main workflow combines `docker compose`, building the `nucleodev/wp-runtime` image, Nginx, PHP-FPM, MariaDB, and Node.
- The project uses `mise` to install tools and bootstrap the local environment; `mise.toml` defines `postinstall = "mise run setup"`.

## Where to find things
- `bin/wpr`: CLI entry point; bootstraps `usage`, validates dependencies, and resolves commands.
- `wpr.usage.kdl`: specification of CLI commands and aliases.
- `commands/`: subcommand implementations (`db/`, `docker/`, `image/`, `projects/`, plus `up.sh` and `down.sh`).
- `lib/`: shared helpers for dependencies, command resolution, YAML configuration loading (`manifest.sh`),
  and PHP configuration resolution (`php.sh`).
- `lib/database.sh` defines the engine-agnostic contract for the `db:*` commands; each engine family is a driver in `lib/database/<driver>.sh` (`mysql`, covering MariaDB and MySQL, `postgres`, and `sqlsrv`).
- `configs/defaults.yml`: default environment values, including the `php.ini` and `php.fpm` defaults.
- `templates/compose.yaml`: base Compose file used when the target project does not provide one.
- `templates/dip.yml` defines the base Dip interactions; the actual Compose file for `wpr docker:dip` must still be resolved by `commands/docker/compose.sh` to avoid drift from the active stack.
- `docker/`: Dockerfile for the `wp-runtime` image, Nginx/PHP configuration, and entry points. PHP limits are
  written by `wpr` to `.wp-runtime/php/zz-wp-runtime.<checksum>.ini` in the project and mounted in `conf.d` (FPM and
  CLI); the php-fpm pool is still generated at container start by `wp-runtime-generate-fpm-conf.sh`.
- PHP configuration changes are applied only by commands that recreate containers (`up`, `create`, `watch`);
  `commands/docker/compose.sh` records the applied state in `.wp-runtime/php/applied.json`, which every other command
  reuses so the ini and container environment stay in step.
- `mise-tasks/`: local setup and formatting automation.
- `.scratch/`: drafts and experiments; do not treat them as authoritative without confirmation.

## Observed conventions
- `bin/wpr`, `mise-tasks/setup.sh`, and `commands/image/prune.sh` use `set -euo pipefail`; preserve that pattern when editing similar executable scripts.
- Files in `lib/` use loading guards (`__WPR_*_LOADED`) and export reusable functions; follow this pattern when extending existing libraries.
- The consuming project configuration is read from `wp-runtime.yml|yaml`, optionally overridden by `wp-runtime.override.yml|yaml`, with `configs/defaults.yml` as fallback; preserve this hierarchy when changing configuration loading.
- Local development SSL certificates must be generated in the consuming project under `.wp-runtime/ssl`, rather than tracked as repository artifacts.
- Write documentation and code comments in English.
- `.editorconfig` is the formatting reference:
  - general defaults: UTF-8, LF, final newline, four spaces, and a maximum width of 120;
  - YAML and JSON use two spaces;
  - Markdown preserves trailing whitespace;
  - `.scratch/` is excluded from `shfmt` rules.

## Repository validation
- The observed automated validation focuses on shell formatting.
- Local hook: `hk.pkl` runs `shfmt` on `**/*.{sh,bash}` at `pre-commit`.
- CI workflow: `.github/workflows/format.yml` runs `shfmt -w .` when shell scripts or formatting files change.
- Local task: `mise run format` runs `shfmt -w .`.
- Tests: `tests/` uses Python `unittest` (`mise run test`); `tests/test_php_config.py` covers PHP configuration
  resolution and the PHP-FPM pool generator, and `tests/test_images.py` covers image tags, labels, and pruning.
- Do not assume type checking or linting beyond what is explicitly configured in the repository.

## Areas requiring care
- `docker/Dockerfile` and `docker/rootfs/` affect the base image and the entire runtime.
- `templates/compose.yaml` defines the CLI fallback/base Compose file, and `commands/docker/compose.sh` controls its selection and assembly.
- `mise.toml`, `mise-tasks/setup.sh`, `hk.pkl`, and `.github/workflows/format.yml` affect bootstrap, hooks, and local/CI automation.
- `commands/image/prune.sh` is destructive and removes Docker images (and stopped containers with `--force`); retain the
  interactive confirmation and never remove active containers. Image selection lives in `lib/images.sh`.
- Image labels are defined in `docker/docker-bake.hcl` and `docker/Dockerfile`; `image:prune` depends on the title and
  version labels. Add one `wp-runtime.addon.<name>` label per new image addon.
- Avoid reading or exposing real contents of `.env` and `.secrets` unless explicitly needed.

## Authoritative sources
- CLI workflow and commands: `wpr.usage.kdl` and `bin/wpr`.
- Local setup and hooks: `mise.toml`, `mise-tasks/setup.sh`, and `hk.pkl`.
- Formatting conventions: `.editorconfig` and `.github/workflows/format.yml`.
- Defaults and configuration structure: `configs/defaults.yml` and `docs/configuration.md`.
- Runtime stack: `templates/compose.yaml`, `commands/docker/compose.sh`, and `docker/Dockerfile`.

## Maintaining this file
- Update this file only with recurring, stable conventions found in the repository code or configuration.
- Move uncommon details or specific workflows to auxiliary documentation only when doing so reduces noise in the root file.
