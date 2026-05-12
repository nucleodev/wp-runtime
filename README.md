# nw-dev

A CLI for starting local WordPress development environments with Docker from `nw-dev.yml`.

## Configuration model

- the active project is the directory where `nw-dev` is run;
- the active project’s `nw-dev.yml` is the environment’s sole authority;
- the active project is implicitly mounted according to `project.kind` and `project.slug`;
- `path_mappings` adds only other projects to the current environment;
- mapped projects only contribute `dev.command` or `dev.services`;
- `path_mappings` in mapped projects are ignored.

## Example

Veja `config-example/nw-dev.yml`.

## Local infrastructure directories

The recommended convention is to keep generated directories under `.nw-dev/`:

- `.nw-dev/wordpress`
- `.nw-dev/uploads`
- `.nw-dev/mariadb`
- `.nw-dev/generated/manifest.json`

## Main commands

### Start the environment

```bash
nw-dev dev:start
```

### Inspect resolved projects and services

```bash
nw-dev projects:list
nw-dev projects:list --format json
```

### Run Docker Compose in the project context

```bash
nw-dev docker:compose ps
nw-dev docker:compose config
```

### Build the base image

```bash
nw-dev image:build
```

## Atalho global

```bash
ln -s "$(pwd)/bin/nw-dev" "${HOME:-/home/$USER}/bin/nw-dev"
```
