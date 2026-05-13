# wp-runtime

A CLI for starting local WordPress development environments with Docker from `wp-runtime.yml`.

## Configuration model

- the active project is the directory where `wpr` is run;
- the active project’s `wp-runtime.yml` is the environment’s sole authority;
- the active project is implicitly mounted according to `project.kind` and `project.slug`;
- `path_mappings` adds only other projects to the current environment;
- mapped projects only contribute `dev.command` or `dev.services`;
- `path_mappings` in mapped projects are ignored.

## Example

See `config-example/wp-runtime.yml`.

## Local infrastructure directories

The recommended convention is to keep generated directories under `.wp-runtime/`:

- `.wp-runtime/wordpress`
- `.wp-runtime/uploads`
- `.wp-runtime/mariadb`

## Main commands

### Start the environment

```bash
wpr dev:start
```

### Inspect resolved projects and services

```bash
wpr projects:list
wpr projects:list --format json
```

### Run Docker Compose in the project context

```bash
wpr docker:compose ps
wpr docker:compose config
```

### Build the base image

```bash
wpr image:build
```

## Atalho global

```bash
ln -s "$(pwd)/bin/wpr" "${HOME:-/home/$USER}/bin/wpr"
```
