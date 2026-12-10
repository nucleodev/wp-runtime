# Configuration

This page describes the configuration model, available options, and a complete example. For installation and a minimal first setup, see the [README](../README.md).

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

## Configuration reference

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

### `php`

Defines PHP limits and directives applied to PHP-FPM and the PHP CLI, without rebuilding the image.

- `php.profile`: base set of limits. Expected values: `small`, `medium`, or `large`. Default: `medium`.
- `php.memory_limit`: PHP memory limit. Accepts a size (`256M`, `1G`) or `-1`. Default: from the profile.
- `php.upload_max_filesize`: maximum upload file size. Default: from the profile.
- `php.post_max_size`: maximum POST body size; also sets the Nginx `client_max_body_size`. Default: from the profile, raised to `upload_max_filesize` when that is larger.
- `php.max_execution_time`: maximum script execution time, in seconds; the Nginx and PHP-FPM timeouts follow it. Default: from the profile.
- `php.max_input_time`: maximum input parsing time, in seconds (`-1` for no limit). Default: `60`.
- `php.max_input_vars`: maximum number of input variables. Default: `2000`.
- `php.fpm.avg_mem_per_child_mb`: estimated memory per PHP-FPM worker, used to calculate `pm.max_children`. Default: `64`.
- `php.fpm.max_requests`: requests handled by each PHP-FPM worker before it is restarted. Default: `1000`.
- `php.ini`: additional PHP directives, such as `opcache.revalidate_freq` or `date.timezone`. Directives that load code (`extension`, `zend_extension`, `auto_prepend_file`, `auto_append_file`, `sendmail_path`, `mail.log`) are not accepted.

Profiles, defined in `configs/php-profiles.yml`:

- `small`: `upload_max_filesize: 15M`, `post_max_size: 20M`, `max_execution_time: 45`, `memory_limit: 96M`. Low limits for small sites with few uploads.
- `medium`: `upload_max_filesize: 15M`, `post_max_size: 20M`, `max_execution_time: 60`, `memory_limit: 128M`. Balanced limits for common sites with moderate uploads.
- `large`: `upload_max_filesize: 30M`, `post_max_size: 40M`, `max_execution_time: 180`, `memory_limit: 256M`. High limits for sites that process large files or heavier scripts.

The profile provides the base values; any key set directly under `php` takes precedence over it.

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

Annotated example:

```yaml
project:
  kind: theme # active project type: theme, plugin, or package
  slug: my-theme # slug used for the logical name and container path

runtime:
  php_version: 8.3 # PHP version in the image
  node_version: 22 # Node version in the image
  include_sqlsrv: false # installs sqlsrv/pdo_sqlsrv when true
  restart: no # container restart policy: no, always, on-failure, or unless-stopped

webserver:
  hostname: localhost # hostname expected in the local environment
  port: 8080 # published HTTP port
  port_ssl: 8443 # published HTTPS port

mariadb:
  version: 12.3 # database image version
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

php:
  profile: large # base limits: small, medium, or large
  memory_limit: 512M # direct values take precedence over the profile
  max_input_vars: 5000
  ini: # additional PHP directives
    opcache.revalidate_freq: 0
    date.timezone: America/Sao_Paulo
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
- `.wp-runtime/php`

Uploads are now always stored under `.wp-runtime/wordpress/wp-content/uploads`.

Development SSL certificates are automatically generated in this directory when the environment starts. The runtime prefers `mkcert` when available and falls back to `openssl`.

`.wp-runtime/php/zz-wp-runtime.ini` is generated from the `php` section every time the environment starts and is mounted read-only in the WordPress container.
