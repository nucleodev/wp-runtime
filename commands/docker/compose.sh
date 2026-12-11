#!/usr/bin/env bash
set -Eeuo pipefail

# Run docker-compose with the configuration applied

requires_wpr_project
load_wpr_runtime_env "$_WPR_CONFIG_FILE" "$_WPR_DEFAULT_CONFIG_FILE"

model_file="$(mktemp)"
override_file="$(mktemp)"
trap 'rm -f "$model_file" "$override_file"' EXIT

build_wpr_model_file "$model_file"
prepare_wpr_host_paths "$model_file"

WPR_RUNTIME__IMAGE_TAG="${WPR_RUNTIME__IMAGE_TAG:?}"
export WPR_RUNTIME__IMAGE_TAG

WPR_WEBSERVER__HOSTNAME="$(jq -r '.webserver.hostname' "$model_file")"
export WPR_WEBSERVER__HOSTNAME

WPR_WEBSERVER__PORT="$(jq -r '.webserver.port' "$model_file")"
export WPR_WEBSERVER__PORT

WPR_WEBSERVER__PORT_SSL="$(jq -r '.webserver.port_ssl' "$model_file")"
export WPR_WEBSERVER__PORT_SSL

WPR_WORDPRESS__DEBUG="$(jq -r '.wordpress.debug' "$model_file")"
export WPR_WORDPRESS__DEBUG

WPR_WORDPRESS__ENVIRONMENT_TYPE="$(jq -r '.wordpress.environment_type' "$model_file")"
export WPR_WORDPRESS__ENVIRONMENT_TYPE

WPR_WORDPRESS__DB_USER="$(jq -r '.wordpress.db_user' "$model_file")"
export WPR_WORDPRESS__DB_USER

WPR_WORDPRESS__DB_PASSWORD="$(jq -r '.wordpress.db_password' "$model_file")"
export WPR_WORDPRESS__DB_PASSWORD

WPR_WORDPRESS__DB_NAME="$(jq -r '.wordpress.db_name' "$model_file")"
export WPR_WORDPRESS__DB_NAME

WPR_WORDPRESS__DB_CHARSET="$(jq -r '.wordpress.db_charset' "$model_file")"
export WPR_WORDPRESS__DB_CHARSET

WPR_WORDPRESS__TABLE_PREFIX="$(jq -r '.wordpress.table_prefix' "$model_file")"
export WPR_WORDPRESS__TABLE_PREFIX

WPR_MARIADB__VERSION="$(jq -r '.mariadb.version' "$model_file")"
export WPR_MARIADB__VERSION

WPR_MARIADB__PORT="$(jq -r '.mariadb.port' "$model_file")"
export WPR_MARIADB__PORT

WPR_MARIADB__ROOT_PASSWORD="$(jq -r '.mariadb.root_password' "$model_file")"
export WPR_MARIADB__ROOT_PASSWORD

WPR_ACTIVE_PROJECT__CONTAINER_PATH="$(jq -r '.active_project.container_path' "$model_file")"
export WPR_ACTIVE_PROJECT__CONTAINER_PATH

WPR_ACTIVE_PROJECT__KIND="$(jq -r '.active_project.kind' "$model_file")"
export WPR_ACTIVE_PROJECT__KIND

WPR_SSL_DIR="$(jq -r '.paths.ssl_dir' "$model_file")"
export WPR_SSL_DIR

WPR_SERVICES_JSON="$(build_wpr_services_payload_json "$model_file")"
export WPR_SERVICES_JSON

###
## Print the Docker Compose subcommand in the arguments: the first one that is not a global option or its value.
###
get_compose_subcommand() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -f | -p | --file | --project-name | --project-directory | --profile | --env-file | --ansi | --progress | \
                --parallel)
                # Skip the option and its value, if any.
                shift
                [[ $# -gt 0 ]] && shift
                ;;
            -*)
                shift
                ;;
            *)
                echo "$1"
                return 0
                ;;
        esac
    done

    return 0
}

# Subcommands that only use or inspect existing containers do not need the image, so they never build it.
# This keeps "wpr down" fast and keeps the db:* commands, which exec into the running database container, from
# rebuilding the WordPress image. Callers that need the image after one of these subcommands (e.g. "wpr dip", which
# only reads "config") set WPR_COMPOSE_REQUIRE_IMAGE=true.
image_required="true"
case "$(get_compose_subcommand "$@")" in
    "" | down | stop | kill | rm | ps | ls | logs | config | top | port | images | events | pause | unpause | \
        version | exec | cp | attach | start | restart | wait | stats)
        image_required="false"
        ;;
esac
if is_true "${WPR_COMPOSE_REQUIRE_IMAGE:-}"; then
    image_required="true"
fi

if is_true "$image_required" && {
    ! current_builder_version="$(get_docker_image_builder_version "$_WPR_IMAGE_NAME:${WPR_RUNTIME__IMAGE_TAG:?}" 2>/dev/null)" \
        || [[ "$_WPR_VERSION" != "$current_builder_version" ]]
}; then
    echo "Imagem \"$_WPR_IMAGE_NAME:$WPR_RUNTIME__IMAGE_TAG\" não encontrada ou não compatível com a versão $_WPR_VERSION do WP Runtime. Executando build..." >&2

    image_build_args=(
        image:build
        --php "${WPR_RUNTIME__PHP_VERSION:?}"
        --node "${WPR_RUNTIME__NODE_VERSION:?}"
        --tag-name "${WPR_RUNTIME__IMAGE_TAG:?}"
    )

    if is_true "${WPR_RUNTIME__INCLUDE_SQLSRV:-}"; then
        image_build_args+=(--include-sqlsrv)
    fi

    # The build is progress output: send it to stderr, so callers that parse this command's stdout
    # (e.g. "config --format json" or "ps --services") only receive Docker Compose output.
    run_wpr "${image_build_args[@]}" >&2
fi

if is_true "$image_required" && {
    ! current_builder_version="$(get_docker_image_builder_version "$_WPR_IMAGE_NAME:${WPR_RUNTIME__IMAGE_TAG:?}" 2>/dev/null)" \
        || [[ "$_WPR_VERSION" != "$current_builder_version" ]]
}; then
    echo "Falha ao construir a imagem \"$_WPR_IMAGE_NAME:$WPR_RUNTIME__IMAGE_TAG\"." >&2
    exit 1
fi

compose_files=(-f "$_WPR_DIR/templates/compose.yaml")
compose_override_files=()

add_compose_file() {
    local target_array_name="${1:?Missing target array name}"
    local file="${2:-}"
    local -n target_array="$target_array_name"

    [[ -n "$file" && -f "$file" ]] || return 1

    target_array+=(-f "$file")
    return 0
}

add_first_existing_compose_file() {
    local target_array_name="${1:?Missing target array name}"
    shift

    local file

    for file in "$@"; do
        if add_compose_file "$target_array_name" "$file"; then
            return 0
        fi
    done

    return 1
}

add_first_existing_compose_file compose_files \
    "${WPR_COMPOSE_FILE:-}" \
    "${COMPOSE_FILE:-}" \
    "$_WPR_PROJECT_ROOT/compose.yaml" \
    "$_WPR_PROJECT_ROOT/compose.yml" \
    "$_WPR_PROJECT_ROOT/docker-compose.yaml" \
    "$_WPR_PROJECT_ROOT/docker-compose.yml" \
    || true

add_first_existing_compose_file compose_override_files \
    "${WPR_COMPOSE_OVERRIDE_FILE:-}" \
    "$_WPR_PROJECT_ROOT/docker-compose.override.yaml" \
    "$_WPR_PROJECT_ROOT/docker-compose.override.yml" \
    "$_WPR_PROJECT_ROOT/compose.override.yaml" \
    "$_WPR_PROJECT_ROOT/compose.override.yml" \
    || true

build_wpr_override() {
    local model_json_file="${1:-}"

    if [[ -z "$model_json_file" || ! -f "$model_json_file" ]]; then
        printf '{}\n'
        return 0
    fi

    jq -n \
        --slurpfile manifest "$model_json_file" '
        ($manifest[0]) as $m |
        ($m.active_project.container_path | startswith("/var/www/html/")) as $activeInWeb |
        ($m.mapped_projects | map(select(.container_path | startswith("/var/www/html/")))) as $webMapped |
        ($m.mapped_projects | map(select(.container_path | startswith("/var/www/packages/")))) as $packageMapped |
        ([
            ($m.paths.wordpress_root_dir + ":/var/www/html"),
            ($m.paths.npm_cache_dir + ":/home/wp-runtime/.npm"),
            ($m.paths.yarn_cache_dir + ":/home/wp-runtime/.yarn/berry"),
            ($m.paths.composer_cache_dir + ":/home/wp-runtime/.composer/cache"),
            ($m.paths.corepack_cache_dir + ":/home/wp-runtime/.cache/node/corepack")
        ]
        + (if $activeInWeb then [($m.active_project.host_path + ":" + $m.active_project.container_path)] else [] end)
        + ($webMapped | map(.host_path + ":" + .container_path))) as $webVolumes |
        (([
            $m.active_project
        ] + $m.mapped_projects)
        | map(.container_path + "/.wp-runtime")
        | unique) as $wordpressTmpfs |
        ([(
            $m.active_project.host_path + ":" + $m.active_project.container_path
        )] + ($m.mapped_projects | map(.host_path + ":" + .container_path))) as $wordpressProjectVolumes |
        {
            services: {
                wordpress: {
                    volumes: ($webVolumes + ($packageMapped | map(.host_path + ":" + .container_path)) + $wordpressProjectVolumes | unique),
                    tmpfs: $wordpressTmpfs
                },
                nginx: {
                    volumes: $webVolumes
                },
                mariadb: {
                    volumes: [($m.paths.mariadb_data_dir + ":/var/lib/mysql")]
                }
            }
        }
    '
}

build_wpr_override "$model_file" >"$override_file"

run_docker_compose \
    --project-name "$_WPR_PROJECT_NAME" \
    --project-directory "$_WPR_PROJECT_ROOT" \
    "${compose_files[@]}" -f "$override_file" "${compose_override_files[@]}" "$@"
