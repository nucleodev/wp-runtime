#!/usr/bin/env bash

set -euo pipefail

is_server_startup_command() {
    [[ -z "${1:-}" || "${1:-}" =~ ^(php-fpm|serve)$ ]]
}

# Check whether this is the WordPress installation check command.
# This command is only an alias for docker-entrypoint.sh, validated by the original WordPress entrypoint.
is_wp_ensure_installed_command() {
    [[ "${1:-}" =~ ^(docker-ensure-installed.sh|docker-ensure-installed|ensure-installed)$ ]]
}

###
## Make the locale in LANG available, generating it when the image does not include it. An unavailable locale never
## prevents the container from starting: C.UTF-8 is used instead.
###
ensure_locale() {
    local requested="${LANG:-}"
    local definition
    local charset="UTF-8"

    # "locale" only writes to stderr when the locale is not available
    if [[ -z "$requested" || -z "$(LC_ALL="$requested" locale 2>&1 >/dev/null)" ]]; then
        return 0
    fi

    # Split "ca_ES.UTF-8@valencia" into the definition "ca_ES@valencia" and the charset "UTF-8"
    definition="${requested%%[.@]*}"
    [[ "$requested" == *@* ]] && definition+="@${requested#*@}"
    if [[ "$requested" == *.* ]]; then
        charset="${requested#*.}"
        charset="${charset%%@*}"
    fi

    # Only root can write to the system locale directory
    if [[ "$(id -u)" == "0" ]] \
        && LC_ALL=C.UTF-8 localedef -i "$definition" -f "$charset" "$requested" >/dev/null 2>&1; then
        return 0
    fi

    echo "Warning: the locale \"$requested\" is not available; using C.UTF-8." >&2
    export LANG="C.UTF-8"
}

run_wordpress_entrypoint() {
    if [[ "$(id -u)" == "0" ]]; then
        exec gosu www-data /usr/local/bin/docker-entrypoint.sh "$@"
    fi

    exec /usr/local/bin/docker-entrypoint.sh "$@"
}

run_dev_runner() {
    # Check whether the php-fpm configuration file needs updating.
    if [[ "$(id -u)" == "0" ]]; then
        bash /usr/local/bin/wp-runtime-generate-fpm-conf.sh
    else
        echo "Aviso: A configuração do php-fpm não foi atualizada porque o usuário atual não possuí permissões."
    fi

    # The development runner must run as root because php-fpm must start as root.
    # The runner drops privileges only for development services such as yarn watch.
    exec /usr/local/bin/wp-runtime-dev-runner.sh
}

run_ensure_installed_command() {
    # Remove the first argument to preserve the default script behavior
    shift

    # Change to the WordPress directory to ensure the command runs in the correct context
    (
        cd /var/www/html
        exec /usr/local/bin/docker-ensure-installed.sh "$@"
    )
}

ensure_locale

# Call the original WordPress entrypoint without changing users if:
# - The container is running as a non-root user (without permission to change UID/GID or use gosu).
# - USER_ID was not provided.
if [[ "$(id -u)" != "0" || -z "${USER_ID:-}" ]]; then
    if is_server_startup_command "$@"; then
        run_dev_runner
    elif is_wp_ensure_installed_command "$@"; then
        run_ensure_installed_command "$@"
    else
        exec /usr/local/bin/docker-entrypoint.sh "$@"
    fi
fi

# GROUP_ID is required when USER_ID is set.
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

if is_server_startup_command "$@"; then
    # Run development services
    run_dev_runner
elif is_wp_ensure_installed_command "$@"; then
    # Call the WordPress installation-check entrypoint, an alias for the original entrypoint of
    # WordPress, validated to run even after changing the user.
    run_ensure_installed_command "$@"
else
    # Forward the command to the original WordPress entrypoint
    run_wordpress_entrypoint "$@"
fi
