# wp-runtime

A CLI for starting local WordPress development environments with Docker from a `wp-runtime.yml` file, optionally overridden by `wp-runtime.override.yml|yaml`.

## Local development

For development setup, local validation, and testing the package before publication, see [CONTRIBUTING.md](./CONTRIBUTING.md).

## Configuration model

- the active project is the directory where `wpr` is run;
- the active project’s `wp-runtime.yml` is the primary tracked environment file;
- `wp-runtime.override.yml|yaml` is optional and allows local overrides without changing the tracked file;
- the override is recursively merged into the main file;
- arrays in the override replace the entire main array;
- the active project is implicitly mounted according to `project.kind` and `project.slug`;
- `path_mappings` adds only other projects to the current environment;
- mapped projects only contribute `dev.command` or `dev.services`;
- mapped projects can also use `wp-runtime.override.yml|yaml` in the sections consumed by the runtime;
- `path_mappings` in mapped projects are ignored.

## Example

See `config-example/wp-runtime.yml`.

## Local infrastructure directories

The recommended convention is to keep generated directories under `.wp-runtime/`:

- `.wp-runtime/wordpress`
- `.wp-runtime/uploads`
- `.wp-runtime/mariadb`

## Override local

Use `wp-runtime.override.yml|yaml` for local development adjustments, such as:

- web server ports and hostname;
- caminhos locais em `path_mappings`;
- `dev.command` ou `dev.services` locais.

This file is ignored by Git by default.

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

### Use Dip in the project context

```bash
wpr docker:dip up
wpr docker:dip php -v
wpr docker:dip wp plugin list
```

The command uses the Compose configuration resolved by `wpr`, so a consuming project does not need its own `dip.yml` for the default case.

### Build the base image

```bash
wpr image:build
```

# Autocomplete

## Bash

```bash
mkdir -p ~/.bash_completions
wpr completion bash > ~/.bash_completions/wpr.bash
echo 'source ~/.bash_completions/wpr.bash' >> ~/.bashrc
```

## ZSH

```bash
mkdir -p ~/.zsh_completions
wpr completion zsh > ~/.zsh_completions/_wpr
echo 'source ~/.zsh_completions/_wpr' >> ~/.zshrc
```

## Fish

```bash
mkdir -p ~/.config/fish/completions
wpr completion fish > ~/.config/fish/completions/wpr.fish
```
