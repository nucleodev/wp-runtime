#!/usr/bin/env bash

set -e

start_proxy_services() {
    if [[ -n "$(command -v socat)" && -n "${WEBSERVER_NAME:-}" ]]; then
        if [[ -n "${SERVER_PORT:-}" ]]; then
            socat "TCP-LISTEN:${SERVER_PORT},fork,reuseaddr" "TCP:${WEBSERVER_NAME}:${SERVER_PORT}" &
        fi

        if [[ -n "${SERVER_PORT_SSL:-}" ]]; then
            socat "TCP-LISTEN:${SERVER_PORT_SSL},fork,reuseaddr" "TCP:${WEBSERVER_NAME}:${SERVER_PORT_SSL}" &
        fi
    fi
}

run_hook_scripts() {
    local hook_stage="${1:-}"
    local script_path

    if [[ -d /legacy-runtime-entrypoint.d && -n "$(ls "/legacy-runtime-entrypoint.d/${hook_stage}-"*.sh 2>/dev/null)" ]]; then
        for script_path in "/legacy-runtime-entrypoint.d/${hook_stage}-"*.sh; do
            echo "* Carregando script $script_path"
            source "$script_path"
        done
    fi
}

run_dev_services() {
    local manifest_path="${NW_DEV_MANIFEST:-/run/nw-dev/manifest.json}"
    local service_payload
    local service_name
    local service_command
    local service_workdir
    local service_project

    echo "== Iniciando serviços de desenvolvimento"

    if [[ ! -f "$manifest_path" ]]; then
        echo "Manifesto do nw-dev não encontrado em $manifest_path" >&2
        exit 1
    fi

    while IFS= read -r service_payload; do
        service_name="$(jq -r '.name' <<<"$service_payload")"
        service_command="$(jq -r '.command' <<<"$service_payload")"
        service_workdir="$(jq -r '.working_dir_container' <<<"$service_payload")"
        service_project="$(jq -r '.project' <<<"$service_payload")"

        if [[ -z "$service_command" || "$service_command" == "null" ]]; then
            continue
        elif [[ ! -d "$service_workdir" ]]; then
            echo "Serviço $service_project/$service_name ignorado: diretório inexistente em $service_workdir" >&2
            continue
        fi

        echo "-- $service_project/$service_name - $service_command"
        (
            cd "$service_workdir"
            exec bash -lc "$service_command"
        ) &
    done < <(jq -c '.services[] | select(.autostart == true)' "$manifest_path")
}

if [[ -z "${1:-}" || "$1" == "php-fpm" ]]; then
    trap "exit" INT TERM ERR
    trap "kill 0" EXIT

    echo "-- Builder Version: $(cat /opt/legacy-runtime-builder-version.txt)"
    echo "-- PHP Version: $(php -r 'echo PHP_VERSION;')"
    echo "-- Composer Version: $(composer --version | sed -En 's|.*Composer version ([0-9.]+) .*|\1|pI')"
    echo "-- Node Version: $(node -v | sed 's/^v//')"
    echo "-- Yarn Version: $(yarn -v)"
    echo

    run_hook_scripts before

    if [[ ! -d "${WORDPRESS_ROOT:-/var/www/html}" ]]; then
        echo "Diretório do WordPress não encontrado em ${WORDPRESS_ROOT:-/var/www/html}" >&2
        exit 1
    fi

    start_proxy_services

    cd "${WORDPRESS_ROOT:-/var/www/html}" && bash /usr/local/bin/docker-entrypoint.sh php-fpm &

    run_dev_services
    run_hook_scripts after

    wait
else
    exec "$@"
fi
