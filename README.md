# WP Runtime

WP Runtime is a CLI for running local WordPress development environments with Docker. Develop a theme, plugin, or package against a configurable WordPress stack with Nginx and MariaDB, and run development services such as asset watchers.

## Installation

### Prerequisites

Install and start [Docker Engine](https://docs.docker.com/engine/install/), including Docker Compose 2.30.2 or later
and the Docker Buildx plugin. The `wpr image:build` command uses `docker buildx bake`. WP Runtime accepts either the
`docker compose` plugin or the standalone `docker-compose` executable.

Install and [activate mise](https://mise.jdx.dev/getting-started.html) in your shell, then install the required CLI tools:

```bash
mise use -g usage@latest jq@latest yq@latest
```

WP Runtime requires the [mikefarah/yq](https://github.com/mikefarah/yq) implementation. `usage` and `jq` must be
available on `PATH` before starting `wpr`. You can install these tools using other package managers if preferred.

### Install WP Runtime

```bash
mise use -g github:nucleodev/wp-runtime@latest
```

### Optional tools

- **mkcert**: generates trusted local development certificates. If it is not installed, `wpr up` uses OpenSSL to
  generate self-signed certificates when needed. Install mkcert and set up its local CA as described in the
  [mkcert documentation](https://github.com/FiloSottile/mkcert#installation).
- **Dip**: required only for `wpr docker:dip`. To install it using mise, install Ruby first:

  ```bash
  mise use -g ruby@latest
  mise use -g gem:dip@latest
  ```

- **bash-completion**: required only for Bash autocomplete; install it using your system package manager.

PHP, Node.js, and MariaDB for the WordPress environment run in containers and do not need separate host installations.


## Quick start

1. In the root of an existing WordPress theme, plugin, or package project, create `wp-runtime.yml`. For example, for a theme:

   ```yaml
   project:
     kind: theme
     slug: my-theme
   ```

   Replace `my-theme` with your project slug. For a plugin or package, set `kind` to `plugin` or `package`. The active project directory is mounted in the corresponding container path.

2. Start the environment from that directory:

   ```bash
   wpr up
   ```

   WP Runtime builds its base image automatically if a compatible image is unavailable. The first build may take time.

3. Open [https://localhost:8443](https://localhost:8443) with the default configuration. If this is a new WordPress installation, complete the WordPress setup in your browser. A self-signed certificate generated with OpenSSL may trigger a browser warning; see the optional mkcert instructions above.

4. Stop the environment when finished:

   ```bash
   wpr down
   ```

## Configuration and data

The minimal configuration uses the defaults in `configs/defaults.yml`, including PHP 8.3, Node.js 22, HTTP port 8080, HTTPS port 8443, and MariaDB port 3306. You can override them in `wp-runtime.yml`. Use an optional `wp-runtime.override.yml` or `wp-runtime.override.yaml` for local changes you do not want to commit.

By default, generated files live under `.wp-runtime/` in the project: WordPress and uploads under `wordpress/`, database files under `mariadb/`, certificates under `ssl/`, and package-manager caches under `home/`. `wpr down` stops the services but does not delete those directories. Add `.wp-runtime/` to your project's `.gitignore` if generated data should not be tracked.

PHP directives (`memory_limit`, `upload_max_filesize`, …) are configured in `php.ini` and PHP-FPM options in
`php.fpm`, following the same defaults, project, and override hierarchy.

See the [configuration reference](docs/configuration.md) for all options, mapped projects, development services, PHP
configuration, environment variables, local overrides, and a detailed example.

## Commands

```bash
wpr up                         # Start the environment
wpr down                       # Stop the environment
wpr projects:list              # Inspect resolved projects and services
wpr projects:list --format json # Credentials masked; add --show-secrets to show them
wpr docker:compose ps          # Run Docker Compose in the project context
wpr docker:compose config
wpr image:build                # Build the configured base image
wpr image:prune                # Remove unused images from previous versions
wpr docker:dip wordpress bash  # Run Dip (requires Dip)
wpr db:export                  # Export the database to <project>-<database>-<timestamp>.<ext>
wpr db:export backup.sql.gz    # Export to a compressed file (.gz or .zst)
wpr db:import backup.sql.gz    # Replace the database with a dump (asks for confirmation)
```

The `db:*` commands require the environment to be running (`wpr up`) and run the database client tools inside the
database container, so no client is needed on the host. Use `-` as the file to stream through stdout/stdin, and
`--database <name>` to target another database. By default, `db:import` drops and recreates the database before
importing; use `--no-reset` to import over the current contents. Each dump is checked before the database is
changed: compressed files must be intact, `pg_dump` archives and SQL Server backups are verified by their own
tools, and SQL scripts must be text for a single database, not made by another engine's dump tool. A SQL script is
only fully checked when it runs, so an import that fails after the reset leaves the database empty.

Use `--engine` to select the database engine; `--service` overrides the Compose service it runs in:

- `mariadb` (default) and `mysql`: target the `mariadb` service and `wordpress.db_name`, connecting as `root` with the
  service's `MARIADB_ROOT_PASSWORD` (or `mariadb.root_password`). Dumps are plain SQL (`.sql`), made with
  `mariadb-dump`/`mysqldump`.
- `postgres`: targets a `postgres` service declared in the project's Compose file, reading `POSTGRES_USER`,
  `POSTGRES_PASSWORD`, and `POSTGRES_DB` from its environment. Dumps use the `pg_dump` custom format (`.dump`, the
  default, restored with `pg_restore`) or plain SQL when the file name ends in `.sql` (applied with `psql`);
  `db:import` detects the format and leaves the restored objects owned by the database owner.
- `sqlsrv`: targets a `sqlsrv` service declared in the project's Compose file, connecting as `sa` with
  `MSSQL_SA_PASSWORD`; `--database` is required. Dumps are native `.bak` backups (`BACKUP`/`RESTORE DATABASE`), so an import
  always replaces the whole database and `--no-reset` is not supported.

Run `wpr --help` to see all commands and options.

### Removing old images

Each WP Runtime version builds its own images, and the replaced ones stay on disk. `wpr image:prune` lists the images
from previous versions and those left untagged by a newer build, then asks for confirmation before removing them. Images
used by any container are kept.

- `--all`: also remove unused images from the current version.
- `--force`: also remove **stopped** containers that use those images. Their volumes are kept, and active containers are
  never removed; run `wpr down` in the project first.
- `--dry-run`: only show what would be removed.
- `--yes`: skip the confirmation.

`wpr image:clear` is an alias of this command. See [image labels](docs/configuration.md#image-labels) to filter images
with Docker directly.

## Updating

```bash
mise upgrade github:nucleodev/wp-runtime@latest
```

## Configure autocomplete

#### Bash

> Note: The `bash-completion` package is required because the generated script uses its helper functions.

```bash
echo '[[ $- == *i* ]] && command -v wpr >/dev/null 2>&1 && source <(wpr completion bash)' >> ~/.bashrc
```

#### ZSH

> Note: ZSH completion must be initialized (`compinit`). Frameworks such as Oh My Zsh usually do this automatically.

```zsh
echo 'command -v wpr >/dev/null 2>&1 && source <(wpr completion zsh)' >> ~/.zshrc
```

#### Fish

```fish
printf '\nif status is-interactive; and type -q wpr\n    wpr completion fish | source\nend\n' >> ~/.config/fish/config.fish
```


## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for development setup, local validation, and release guidance.

## License

WP Runtime is available under the [MIT License](LICENSE).
