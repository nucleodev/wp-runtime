#!/usr/bin/env bash

set -euo pipefail

is_dev_command() {
    [[ -z "${1:-}" || "${1:-}" =~ ^(php-fpm|start|dev|server)$ ]]
}

run_wordpress_entrypoint() {
    if [[ "$(id -u)" == "0" ]]; then
        exec gosu www-data /usr/local/bin/wordpress-entrypoint.sh "$@"
    fi

    exec /usr/local/bin/wordpress-entrypoint.sh "$@"
}

run_dev_runner() {
    # The development runner must run as root because php-fpm must start as root.
    # The runner drops privileges only for development services such as yarn watch.
    exec /usr/local/bin/wp-runtime-dev-runner.sh
}

# If the container is already running as a non-root user, UID/GID cannot be changed and gosu cannot be used.
if [[ "$(id -u)" != "0" ]]; then
    if is_dev_command "$@"; then
        exec /usr/local/bin/wp-runtime-dev-runner.sh
    fi

    exec /usr/local/bin/wordpress-entrypoint.sh "$@"
fi

# If USER_ID was not provided, use default WordPress behavior except for explicit developer commands.
if [[ -z "${USER_ID:-}" ]]; then
    if is_dev_command "$@"; then
        run_dev_runner
    fi

    exec /usr/local/bin/wordpress-entrypoint.sh "$@"
fi

# USER_ID was provided, so GROUP_ID must also be provided.
if [[ -z "${GROUP_ID:-}" ]]; then
    echo "GROUP_ID deve ser definido quando USER_ID for definido" >&2
    exit 1
fi

if [[ ! "$USER_ID" =~ ^[0-9]+$ || ! "$GROUP_ID" =~ ^[0-9]+$ ]]; then
    echo "USER_ID e GROUP_ID devem ser numéricos quando definidos" >&2
    exit 1
fi

if [[ "$USER_ID" == "0" || "$GROUP_ID" == "0" ]]; then
    echo "USER_ID e GROUP_ID não podem ser 0" >&2
    exit 1
fi

# Set the www-data user ID to the real development user ID
if [[ "$(id -u www-data)" != "$USER_ID" || "$(id -g www-data)" != "$GROUP_ID" ]]; then
    # Change the www-data user ID
    groupmod -o -g "$GROUP_ID" www-data
    usermod -o -u "$USER_ID" www-data

    # Fix files stored in the runtime user directory
    chown -R www-data:www-data /home/wp-runtime
fi

if is_dev_command "$@"; then
    # Run development services
    run_dev_runner
else
    # Forward the command to the original WordPress entrypoint
    run_wordpress_entrypoint "$@"
fi
