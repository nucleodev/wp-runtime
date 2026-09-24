#!/usr/bin/env bash

set -euo pipefail

# shellcheck source=/dev/null
source /usr/local/share/wp-runtime/build-info.env

cleanup() {
    local pids=()

    mapfile -t pids < <(jobs -pr)

    if ((${#pids[@]} > 0)); then
        kill "${pids[@]}" 2>/dev/null || true
        wait "${pids[@]}" 2>/dev/null || true
    fi
}

start_proxy_services() {
    if ! command -v socat >/dev/null 2>&1 || [[ -z "${WEBSERVER_NAME:-}" ]]; then
        return 0
    fi

    if [[ -n "${SERVER_PORT:-}" ]]; then
        socat "TCP-LISTEN:${SERVER_PORT},fork,reuseaddr" "TCP:${WEBSERVER_NAME}:${SERVER_PORT}" &
    fi

    if [[ -n "${SERVER_PORT_SSL:-}" ]]; then
        socat "TCP-LISTEN:${SERVER_PORT_SSL},fork,reuseaddr" "TCP:${WEBSERVER_NAME}:${SERVER_PORT_SSL}" &
    fi
}

run_as_runtime_user() {
    if [[ "$(id -u)" == "0" ]]; then
        exec gosu www-data "$@"
    fi

    exec "$@"
}

prepare_package_manager() {
    local service_command="$1"
    local service_workdir="$2"
    local lock_file="/tmp/wp-runtime-corepack.lock"

    # Only prepare Corepack/Yarn for commands that use yarn
    if [[ ! "$service_command" =~ (^|[[:space:]])yarn([[:space:]]|$) ]]; then
        return 0
    fi

    # Ignore invalid project directories and non-Node projects
    if [[ ! -d "$service_workdir" || ! -f "$service_workdir/package.json" ]]; then
        return 0
    fi

    echo "-- Preparando package manager em $service_workdir"

    (
        flock 200

        cd "$service_workdir"

        if [[ "$(id -u)" == "0" ]]; then
            gosu www-data bash -lc 'yarn --version >/dev/null'
        else
            bash -lc 'yarn --version >/dev/null'
        fi
    ) 200>"$lock_file"
}

run_dev_services() {
    local services_json="${WPR_SERVICES_JSON:-[]}"
    local service_payload
    local service_command
    local service_workdir

    echo "== Iniciando serviços de desenvolvimento"

    if ! jq -e 'type == "array" and all(.[]; (.workdir | type == "string") and (.command | type == "string"))' >/dev/null <<<"$services_json"; then
        echo "WPR_SERVICES_JSON inválido" >&2
        exit 1
    fi

    # First stage: prepare package managers serially
    # This prevents concurrent Corepack/Yarn downloads using the same cache
    while IFS= read -r service_payload; do
        service_command="$(jq -r '.command' <<<"$service_payload")"
        service_workdir="$(jq -r '.workdir' <<<"$service_payload")"

        if [[ -z "$service_command" || "$service_command" == "null" ]]; then
            continue
        elif [[ ! -d "$service_workdir" ]]; then
            echo "Serviço ignorado: diretório inexistente em $service_workdir" >&2
            continue
        fi

        prepare_package_manager "$service_command" "$service_workdir"
    done < <(jq -c '.[]' <<<"$services_json")

    # Second pass: start services in parallel
    while IFS= read -r service_payload; do
        service_command="$(jq -r '.command' <<<"$service_payload")"
        service_workdir="$(jq -r '.workdir' <<<"$service_payload")"

        if [[ -z "$service_command" || "$service_command" == "null" ]]; then
            continue
        elif [[ ! -d "$service_workdir" ]]; then
            echo "Serviço ignorado: diretório inexistente em $service_workdir" >&2
            continue
        fi

        echo "-- $service_workdir - $service_command"
        (
            cd "$service_workdir"
            run_as_runtime_user bash -lc "$service_command"
        ) &
        sleep 2
    done < <(jq -c '.[]' <<<"$services_json")
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

#echo "-- User ID: $(id -u) - $(id -u www-data)"
#echo "-- Group ID: $(id -g) - $(id -g www-data)"
echo "-- Build Version: $WP_RUNTIME_VERSION"
echo "-- Build Date: $WP_RUNTIME_BUILD_DATE"
echo "-- PHP Version: $(php -r 'echo PHP_VERSION;')"
echo "-- Composer Version: $(composer --version | sed -En 's|.*Composer version ([0-9.]+) .*|\1|pI')"
echo "-- Node Version: $(node -v | sed 's/^v//')"
echo

if [[ ! -d /var/www/html ]]; then
    echo "Diretório do WordPress não encontrado em /var/www/html" >&2
    exit 1
fi

start_proxy_services

(
    cd /var/www/html
    # php-fpm must be started as root.
    # Its worker processes use the user/group configured in php-fpm.
    exec bash /usr/local/bin/docker-entrypoint.sh php-fpm
) &

run_dev_services

wait -n
