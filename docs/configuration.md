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
- `runtime.timezone`: time zone of the WordPress container (`TZ`), as an IANA name such as `America/New_York`. Default:
  `UTC`. PHP does not read it: use `date.timezone` in `php.ini` for PHP, and the WordPress settings for the site.
- `runtime.locale`: system locale of the WordPress container (`LANG`), such as `pt_BR.UTF-8`. Default: `en_US.UTF-8`.
  The image includes `de_DE`, `en_GB`, `en_US`, `es_ES`, `fr_FR`, `it_IT`, `ja_JP`, `ko_KR`, `nl_NL`, `pl_PL`, `pt_BR`,
  `pt_PT`, `ru_RU`, `tr_TR`, `zh_CN`, and `zh_TW`, all in UTF-8. Any other locale is generated whenever a container
  starts, which adds about a second to each command. Every available locale also works with PHP `setlocale()`.

`runtime.timezone` and `runtime.locale` do not require an image rebuild: run `wpr up` to apply them.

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

The local certificate covers `webserver.hostname` and its direct subdomains. An existing certificate is never replaced:
after changing the hostname, delete `self-signed.crt` and `self-signed.key` from `.wp-runtime/ssl` and run `wpr up`.

#### Multisite

Subdirectory networks (`https://localhost:8443/site2/`) and subdomain networks work without extra Nginx configuration.
WordPress does not allow a subdomain network when the main domain is exactly `localhost`, so use a name under it:

```yaml
webserver:
  hostname: my-site.localhost # sites use site2.my-site.localhost
```

Most browsers resolve every name ending in `.localhost` to the local machine, so `/etc/hosts` does not need to be
changed. Other domains, such as `my-site.test`, need an entry for each subdomain.

Networks created before WordPress 3.5 that still serve uploads from `/files/` (`ms-files.php`) are not supported.

### `mariadb`

Defines the local database version and how it is exposed.

- `mariadb.version`: MariaDB image version.
- `mariadb.port`: published MariaDB port.
- `mariadb.root_password`: MariaDB root user password.

### `php`

Defines PHP directives and PHP-FPM options applied without rebuilding the image. Values follow the same hierarchy as
the rest of the configuration: `configs/defaults.yml`, then `wp-runtime.yml`, then `wp-runtime.override.yml|yaml`.
Use the project file for values shared with the team (for example, limits close to production) and the override to
test other values locally. Empty or `null` values fall back to the lower layer.

Defaults:

```yaml
php:
  ini:
    memory_limit: 128M
    upload_max_filesize: 64M
    post_max_size: 96M
    max_execution_time: 90
    max_input_time: 60
    max_input_vars: 2000
    display_errors: false

  fpm:
    avg_mem_per_child_mb: 64
    # request_terminate_timeout: automatic (see below)
    pm:
      max_requests: 1000
```

#### `php.ini`

PHP directives written to `.wp-runtime/php/zz-wp-runtime.<checksum>.ini`, mounted in `conf.d` as `zz-wp-runtime.ini`
and read by PHP-FPM and the PHP CLI.
Every PHP directive is set here, with its full name as the key (`opcache.revalidate_freq`, not a nested `opcache`
object). The list is open: directives besides the defaults above are accepted.

- Values must be text, numbers, or booleans (`true`/`false` are written as `On`/`Off`); line breaks, null characters,
  and `${` are rejected.
- Strings are written quoted, so PHP keeps them as text (`session.cookie_samesite: NONE` stays `"NONE"` instead of
  becoming a boolean). The exceptions are single `E_*` constants and constant expressions, such as
  `error_reporting: E_ALL & ~(E_DEPRECATED | E_STRICT)`, written unquoted so PHP evaluates them: constants or integers
  joined by `&`, `|`, and `^`, with `~`, `!`, and parentheses. Expressions with unbalanced or empty parentheses are
  rejected.
- Directives with specific validation:
  - `memory_limit`: size (`256M`, `1G`) or `-1`.
  - `upload_max_filesize`: size.
  - `post_max_size`: size, or `0` for no limit. Also sets the Nginx `client_max_body_size`. Must be greater than or
    equal to `upload_max_filesize`; a warning is shown when it leaves less than `1M` above it, since the multipart
    body of an upload at the limit would be rejected.
  - `max_execution_time`: integer seconds, `0` for no limit.
  - `max_input_time`: integer seconds, `-1` for no limit.
  - `max_input_vars`: integer greater than or equal to `1`.
- When `post_max_size` comes from the defaults and `upload_max_filesize` is raised, `post_max_size` grows to
  `upload_max_filesize` plus a margin for multipart boundaries, part headers, and the other form fields (25% of the
  upload limit, at least `1M`). A `post_max_size` set by the project or the override is never changed.
- Directives that load or execute code are rejected: `extension`, `zend_extension`, `extension_dir`,
  `auto_prepend_file`, `auto_append_file`, `opcache.preload`, `opcache.preload_user`, `ffi.preload`, `sendmail_path`,
  and `mail.log`.

#### `php.fpm`

Options of the PHP-FPM pool generated at container start. Only the options below are accepted; any other produces an
error.

- `php.fpm.avg_mem_per_child_mb`: **wp-runtime parameter**, not a PHP-FPM directive. Estimated memory per worker, used
  with the container CPU and memory limits to calculate `pm.max_children` and the spare server counts.
- `php.fpm.request_terminate_timeout`: integer seconds, `0` to disable. When omitted, it is `max_execution_time + 5`,
  or `0` when `max_execution_time` is `0`. An explicit value replaces the automatic one; a warning is shown when it is
  not greater than `max_execution_time`.

  The automatic value follows the configured `max_execution_time`, not limits raised at runtime. `set_time_limit()`,
  called by WordPress core and plugin updates, imports, and other long tasks (for example, `set_time_limit(300)`),
  cannot extend a request beyond `request_terminate_timeout`: PHP-FPM ends the worker and Nginx returns `502`, which
  can leave the task half done. When a project runs such tasks through the web server, set
  `php.fpm.request_terminate_timeout` explicitly to the longest time they need, or to `0` to disable it.
- `php.fpm.pm.max_requests`: requests handled by each worker before it is restarted (`0` for no limit).

Reserved options, set by wp-runtime, are rejected:

- the process manager mode (`pm = dynamic`) and `pm.max_children`, `pm.start_servers`, `pm.min_spare_servers`, and
  `pm.max_spare_servers`, calculated from `avg_mem_per_child_mb`;
- `listen`, `listen.*`, `user`, `group`, `clear_env`, `env`, `catch_workers_output`, `decorate_workers_output`,
  `access.log`, and `slowlog`;
- `php_value`, `php_admin_value`, `php_flag`, and `php_admin_flag`: use `php.ini` instead.

#### Derived Nginx values

- `client_max_body_size` is the effective `post_max_size`.
- `fastcgi_read_timeout` is the effective `request_terminate_timeout` plus 5 seconds, so PHP-FPM, not Nginx, ends slow
  requests; `3600s` when `request_terminate_timeout` is `0`.

`wpr projects:list` shows the effective values of the current configuration, where each one comes from
(`defaults.yml`, `wp-runtime.yml`, `wp-runtime.override.yml`, or `auto`), and whether they match the last applied
configuration or wait for the next `wpr up`. The recorded configuration remains after `wpr down`, even though the
containers have been removed. In `--format json`, `php_status` is `applied`, `pending`, `not_applied`, or `invalid`.
Warnings about valid PHP configuration are printed to standard error. Values
that are credentials are masked in the table and in `--format json`: the database passwords and other keys such as
`*_token` or `api_key`, and PHP directives whose names look like credentials (ending in `token`, `key`, `secret`,
`password`, `pw`, or `license`, such as `datadog.api_key`). Use `--show-secrets` to show them; scripts that read
credentials from `wpr projects:list --format json` (for example, `.wordpress.db_password`) need this flag.

#### When changes apply

PHP changes are applied when containers are created: by `wpr up`, or by `wpr docker:compose up`, `create`, or `watch`
(without `--no-recreate`, or `--no-up` for `watch`). These commands first run `docker compose up --no-start` with the
same service selection. Before that step, the previously applied state is marked pending because some containers may be recreated even if the
step fails. When there is no previous state, the attempted configuration is recorded as pending. After the step
succeeds, its configuration is recorded. A partial update can leave services on different
configurations and is reported as pending until a full update succeeds. Other commands (`run`, `scale`, `start`,
`restart`, `exec`, `stop`, `down`, ...) reuse the last recorded configuration. These commands, and `wpr down`, also keep
working when the PHP configuration is invalid; the commands that apply it report the error. `wpr projects:list` also
works with an invalid configuration and shows the error in place of the PHP values (`php_config_error` in `--format json`).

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

### Credentials for the `wordpress` container

The following variables are optional and are passed to the `wordpress` container. They are read from the shell
environment or from the active project's `.env` file. When they are not set, they reach the container empty and do not
affect Composer, npm, or Yarn.

- `GITHUB_TOKEN`: exposed as-is inside the container, for scripts that need it.
- `NODE_AUTH_TOKEN`: token for npm/Yarn registries that require authentication, such as GitHub Packages.
- `COMPOSER_AUTH`: full Composer authentication JSON, using the same structure as `auth.json`. Use it for any
  authentication method supported by Composer.
- `COMPOSER_GITHUB_TOKEN`: GitHub token only. `wp-runtime` uses it to build
  `COMPOSER_AUTH={"github-oauth":{"github.com":"<token>"}}`, which allows Composer to access private GitHub
  repositories.

> Use either `COMPOSER_AUTH` or `COMPOSER_GITHUB_TOKEN`. If both are set, `COMPOSER_AUTH` takes precedence and 
> `COMPOSER_GITHUB_TOKEN` is ignored.

Example `.env` in the active project:

```dotenv
NODE_AUTH_TOKEN="ghp_..."
COMPOSER_GITHUB_TOKEN="ghp_..."
```

## Example

Annotated example:

```yaml
project:
  kind: theme # active project type: theme, plugin, or package
  slug: my-theme # slug used for the logical name and container path

runtime:
  php_version: 8.5 # PHP version in the image
  node_version: 26 # Node version in the image
  include_sqlsrv: false # installs sqlsrv/pdo_sqlsrv when true
  restart: no # container restart policy: no, always, on-failure, or unless-stopped
  timezone: UTC # container time zone (IANA name)
  locale: en_US.UTF-8 # container system locale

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
  ini:
    memory_limit: 256M # values shared with the team, e.g. close to production
    upload_max_filesize: 128M # post_max_size grows automatically to 160M
    max_execution_time: 120 # request_terminate_timeout becomes 125 and fastcgi_read_timeout 130s
    opcache.revalidate_freq: 0 # any other PHP directive, by its full name
    date.timezone: America/Sao_Paulo
  fpm:
    avg_mem_per_child_mb: 96 # wp-runtime parameter used to calculate pm.max_children
    pm:
      max_requests: 500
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

php:
  ini:
    memory_limit: 512M # local test without changing wp-runtime.yml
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

`.wp-runtime/php/zz-wp-runtime.<checksum>.ini` is generated from `php.ini` when the PHP configuration is applied and is mounted read-only in the WordPress container. Each content gets its own file, never rewritten, so running containers keep theirs until they are recreated; After a successful update, unused INIs are removed only when Docker confirms that no container belonging to the current Compose project mounts them or a parent directory. Stopped and one-off project containers are included; if inspection fails, cleanup is skipped. Temporary files are retained because another process may be writing them. A partial update is reported as pending until a full update succeeds. A one-off container created with `wpr docker:compose run` (without `--rm`) before an apply keeps working while it runs, but must be recreated to start again. `.wp-runtime/php/applied.json` records the applied ini file and the PHP-FPM and Nginx values passed with it; it is marked pending before an apply and updated with the new values after a successful apply. The image ships a fallback ini with the `configs/defaults.yml` values, used only when the image runs without `wpr`.

## Image labels

Images built by `wpr` have these labels, which the containers created from them inherit:

| Label                              | Value                                                                           |
|------------------------------------|---------------------------------------------------------------------------------|
| `org.opencontainers.image.title`   | `WP Runtime`                                                                    |
| `org.opencontainers.image.version` | `wpr` version that built the image                                              |
| `org.opencontainers.image.created` | build date                                                                      |
| `wp-runtime.php.version`           | PHP version requested for the build                                             |
| `wp-runtime.node.version`          | Node version requested for the build                                            |
| `wp-runtime.build.environment`     | `development` when built from the `wp-runtime` Git repository; absent otherwise |
| `wp-runtime.addon.<name>`          | `true` when the addon is installed; absent otherwise (currently: `sqlsrv`)      |

The `wordpress`, `nginx`, and `mariadb` containers also have `wp-runtime.project`, with the project name.

```bash
docker image ls --all --filter label=wp-runtime.addon.sqlsrv=true
docker container ls --all --filter label=wp-runtime.project=my-project
```
