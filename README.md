# WP Runtime

A CLI for starting local WordPress development environments with Docker from a `wp-runtime.yml` file, optionally overridden by `wp-runtime.override.yml|yaml`.

## Local development

For development setup, local validation, and testing the package before publication, see [CONTRIBUTING.md](./CONTRIBUTING.md).

## Installation

```bash
mise use -g github:nucleodev/wp-runtime@latest
```

## Updating

```bash
mise upgrade github:nucleodev/wp-runtime@latest
```

## Configure autocomplete

#### Bash

> Note: The `bash-completion` package is required because the generated script uses its helper functions.

```bash
echo '[[ $- == *i* ]] && command -v wpr >/dev/null 2>&1 && source <(wpr completion bash)' >> ~/.bashrc
````

#### ZSH

> Note: ZSH completion must be initialized (`compinit`). Frameworks such as Oh My Zsh usually do this automatically.

```zsh
echo 'command -v wpr >/dev/null 2>&1 && source <(wpr completion zsh)' >> ~/.zshrc
```

#### Fish

```fish
printf '\nif status is-interactive; and type -q wpr\n    wpr completion fish | source\nend\n' >> ~/.config/fish/config.fish
```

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

## `wp-runtime.yml` reference

### `project`

Defines the structural identity of the active project.

- `project.kind`: active project type. Expected values: `theme`, `plugin`, or `package`.
- `project.slug`: slug used to derive the logical project name and container path.

### `runtime`

Defines the base image and the settings required for the environment.

- `runtime.php_version`: PHP version used by the image.
- `runtime.node_version`: Node version used by the image.
- `runtime.include_sqlsrv`: whether to install the `sqlsrv` and `pdo_sqlsrv` drivers in the image.
- `runtime.restart`: container restart policy. Expected values: `no`, `always`, `on-failure`, or `unless-stopped`.

### `wordpress`

Defines WordPress and database connection settings.

- `wordpress.debug`: enables `WP_DEBUG`.
- `wordpress.environment_type`: value of `WP_ENVIRONMENT_TYPE`.
- `wordpress.db_user`: database user used by WordPress.
- `wordpress.db_password`: database password used by WordPress.
- `wordpress.db_name`: WordPress database name.
- `wordpress.db_charset`: database character set.
- `wordpress.table_prefix`: WordPress table prefix.

### `webserver`

Defines how Nginx is exposed locally.

- `webserver.hostname`: hostname expected by the local environment.
- `webserver.port`: published HTTP port.
- `webserver.port_ssl`: published HTTPS port.

### `mariadb`

Defines the local database version and how it is exposed.

- `mariadb.version`: MariaDB image version.
- `mariadb.port`: published MariaDB port.
- `mariadb.root_password`: MariaDB root user password.

### `path_mappings`

Controls persistent local paths and additional projects loaded into the environment.

- `path_mappings.wordpress_root_dir`: local directory used as the WordPress root.
- `path_mappings.mariadb_data_dir`: persistent local MariaDB directory.
- `path_mappings.ssl_dir`: local directory storing automatically generated development SSL certificates.
- `path_mappings.npm_cache_dir`: local directory mounted at `/home/wp-runtime/.npm`.
- `path_mappings.yarn_cache_dir`: local directory mounted at `/home/wp-runtime/.yarn/berry`.
- `path_mappings.composer_cache_dir`: local directory mounted at `/home/wp-runtime/.composer/cache`.
- `path_mappings.corepack_cache_dir`: local directory mounted at `/home/wp-runtime/.cache/node/corepack`.
- `path_mappings.themes`: additional themes mounted in the environment.
- `path_mappings.plugins`: additional plugins mounted in the environment.
- `path_mappings.packages`: additional packages mounted in the environment.

Each item in `themes`, `plugins`, or `packages` uses its key as the mapped project’s logical slug and accepts:

- `path`: local path to the mapped project.
- `dev.import`: controls import of the mapped project’s `dev` block. The currently supported value is `auto`; `none` disables importing.

The internal `path_mappings` of mapped projects are ignored; the runtime only consumes their `dev.command`, `dev.services`, and `dev.detect.*`.

### `dev`

Defines how the runtime discovers or starts auxiliary development services.

#### `dev.command`

A single development command associated with the project.

#### `dev.services`

An explicit list of development services.

Each item accepts:

- `name`: logical service name.
- `command`: command executed in the container.
- `working_dir`: project-relative directory where the command runs.
- `autostart`: when `true`, starts automatically with the environment.

#### `dev.detect`

Configures automatic detection of scripts in `package.json` when `dev.command` and `dev.services` are not defined.

- `dev.detect.enabled`: enables or disables automatic detection.
- `dev.detect.scripts_priority`: priority order for scripts searched in `package.json`.

### Local override

`wp-runtime.override.yml|yaml` can override any of these keys locally.

- objects are merged recursively;
- arrays replace the entire array from the main file.
- `path_mappings.uploads_dir` was removed; if you have data in `.wp-runtime/uploads`, move it manually to `.wp-runtime/wordpress/wp-content/uploads` before starting the new version.

## Environment variables

- `WPR_DOCKER_WORDPRESS_WORKING_DIR`: changes the WordPress container working directory. The default is the project mount directory plus the path relative to the root.

## Example

See `config-example/wp-runtime.yml`.

Annotated example:

```yaml
project:
  kind: theme # active project type: theme, plugin, or package
  slug: araguaia # slug used for the logical name and container path

runtime:
  php_version: 8.2 # PHP version in the image
  node_version: 22 # Node version in the image
  include_sqlsrv: false # installs sqlsrv/pdo_sqlsrv when true
  restart: no # container restart policy: no, always, on-failure, or unless-stopped

webserver:
  hostname: localhost # hostname expected in the local environment
  port: 8080 # published HTTP port
  port_ssl: 8443 # published HTTPS port

mariadb:
  version: 10.11 # database image version
  port: 3306 # published MariaDB port

path_mappings:
  wordpress_root_dir: ./.wp-runtime/wordpress # persistent local WordPress root
  mariadb_data_dir: ./.wp-runtime/mariadb # persistent MariaDB data
  ssl_dir: ./.wp-runtime/ssl # local SSL certificate directory generated by the runtime
  npm_cache_dir: ./.wp-runtime/home/npm # npm cache mounted at /home/wp-runtime/.npm
  yarn_cache_dir: ./.wp-runtime/home/yarn/berry # Yarn cache mounted at /home/wp-runtime/.yarn/berry
  composer_cache_dir: ./.wp-runtime/home/composer/cache # Composer cache mounted at /home/wp-runtime/.composer/cache
  corepack_cache_dir: ./.wp-runtime/home/node/corepack # Corepack cache mounted at /home/wp-runtime/.cache/node/corepack

  plugins:
    example-plugin:
      path: <path-to>/example-plugin # mapped project local path
      dev:
        import: auto # imports dev.command/dev.services from the mapped project

  packages:
    design-system:
      path: <path-to>/design-system
      dev:
        import: auto

dev:
  services:
    - name: watch # logical name of the development service
      command: yarn watch # command executed in the WordPress container
      working_dir: . # project-relative directory
      autostart: true # starts automatically with the environment
```

Optional local override:

```yaml
# wp-runtime.override.yml
webserver:
  port: 8081

# uploads are now always stored in ./.wp-runtime/wordpress/wp-content/uploads

dev:
  services:
    - name: watch
      command: yarn watch:local
      working_dir: .
      autostart: true
```

## Local infrastructure directories

The recommended convention is to keep generated directories under `.wp-runtime/`:

- `.wp-runtime/wordpress`
- `.wp-runtime/mariadb`
- `.wp-runtime/ssl`
- `.wp-runtime/home`

Uploads are now always stored under `.wp-runtime/wordpress/wp-content/uploads`.

Development SSL certificates are automatically generated in this directory when the environment starts. The runtime prefers `mkcert` when available and falls back to `openssl`.

## Main commands

### Start environment services

```bash
wpr up
```

### Stop environment services

```bash
wpr down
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
wpr docker:dip wordpress bash
wpr docker:dip php -v
wpr docker:dip wp plugin list
```

The command uses the Compose configuration resolved by `wpr`, so a consuming project does not need its own `dip.yml` for the default case.

### Build the base image

> The image name format is `nucleodev/wp-runtime:php{php_version}-node{node_version}[{-sqlsrv}]`.  
> For example, `nucleodev/wp-runtime:php8.2-node22` or `nucleodev/wp-runtime:php8.2-node22-sqlsrv`.

```bash
wpr image:build
```
