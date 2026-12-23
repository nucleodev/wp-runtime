#!/usr/bin/env bash
set -Eeuo pipefail

# Run docker-compose with the configuration applied

requires_wpr_project
load_wpr_runtime_env "$_WPR_CONFIG_FILE" "$_WPR_DEFAULT_CONFIG_FILE"

model_file="$(mktemp)"
override_file="$(mktemp)"
php_pending_state_file="$(mktemp)"
trap 'rm -f "$model_file" "$override_file" "$php_pending_state_file"' EXIT

# Only commands that apply the PHP configuration need it to be valid. The others (stop, down, ps, exec, run, config,
# ...) use the applied configuration, so they keep working while the project files hold an invalid one.
if ! wpr_compose_applies_php_config "$@"; then
    export _WPR_IGNORE_INVALID_PHP_CONFIG=1
fi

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

# Applying commands use the current PHP configuration. Other commands reuse the most recently applied values.
# A partial apply can leave containers on different configurations, so its state remains pending. Old INIs are
# retained while project containers can access them, including containers outside the active Compose profiles.
php_dir="$(jq -r '.paths.php_dir' "$model_file")"
php_state_file="$php_dir/applied.json"
php_applied_ini_file=""
# A state in another format (or unreadable) is treated as missing: it is written again from the current configuration
if is_wpr_php_state_current "$php_state_file"; then
    php_applied_ini_file="$php_dir/$(jq -r '.ini_file // ""' "$php_state_file")"
fi

php_applying=false
if wpr_compose_applies_php_config "$@"; then
    php_applying=true
    php_ini_file="$(write_wpr_php_ini_file "$model_file" "$php_dir")"
    write_wpr_php_state "$model_file" "$php_ini_file" "$php_pending_state_file"
    php_values_file="$php_pending_state_file"
else
    php_values_file="$php_state_file"
    if [[ ! -f "$php_applied_ini_file" ]]; then
        php_ini_file="$(write_wpr_php_ini_file "$model_file" "$php_dir")"
        write_wpr_php_state "$model_file" "$php_ini_file" "$php_pending_state_file"
        php_values_file="$php_pending_state_file"
    fi
fi

WPR_PHP__INI_FILE="$php_dir/$(jq -r '.ini_file' "$php_values_file")"
export WPR_PHP__INI_FILE

WPR_PHP__FPM__AVG_MEM_PER_CHILD_MB="$(jq -r '.fpm.avg_mem_per_child_mb' "$php_values_file")"
export WPR_PHP__FPM__AVG_MEM_PER_CHILD_MB

WPR_PHP__FPM__REQUEST_TERMINATE_TIMEOUT="$(jq -r '.fpm.request_terminate_timeout' "$php_values_file")"
export WPR_PHP__FPM__REQUEST_TERMINATE_TIMEOUT

WPR_PHP__FPM__PM__MAX_REQUESTS="$(jq -r '.fpm.pm.max_requests' "$php_values_file")"
export WPR_PHP__FPM__PM__MAX_REQUESTS

WPR_NGINX__CLIENT_MAX_BODY_SIZE="$(jq -r '.nginx.client_max_body_size' "$php_values_file")"
export WPR_NGINX__CLIENT_MAX_BODY_SIZE

WPR_NGINX__FASTCGI_READ_TIMEOUT="$(jq -r '.nginx.fastcgi_read_timeout' "$php_values_file")"
export WPR_NGINX__FASTCGI_READ_TIMEOUT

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

###
## Succeed when the runtime image exists and was built by the current WP Runtime version.
###
is_wpr_image_current() {
    local current_builder_version

    current_builder_version="$(
        get_docker_image_builder_version "$_WPR_IMAGE_NAME:${WPR_RUNTIME__IMAGE_TAG:?}" 2>/dev/null
    )" && [[ "$_WPR_VERSION" == "$current_builder_version" ]]
}

if is_true "$image_required" && ! is_wpr_image_current; then
    echo "Image \"$_WPR_IMAGE_NAME:$WPR_RUNTIME__IMAGE_TAG\" not found or not compatible with WP Runtime" \
        "$_WPR_VERSION. Building it..." >&2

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

if is_true "$image_required" && ! is_wpr_image_current; then
    echo "Failed to build the image \"$_WPR_IMAGE_NAME:$WPR_RUNTIME__IMAGE_TAG\"." >&2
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
        --arg php_ini_file "${WPR_PHP__INI_FILE:?}" \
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
        [($php_ini_file + ":/usr/local/etc/php/conf.d/zz-wp-runtime.ini:ro")] as $phpIniVolumes |
        {
            services: {
                wordpress: {
                    volumes: (
                        ($webVolumes + ($packageMapped | map(.host_path + ":" + .container_path))
                            + $wordpressProjectVolumes | unique)
                        + $phpIniVolumes
                    ),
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

compose_base_args=(
    --project-name "$_WPR_PROJECT_NAME"
    --project-directory "$_WPR_PROJECT_ROOT"
    "${compose_files[@]}" -f "$override_file" "${compose_override_files[@]}"
)
compose_args=("$@")

if [[ "$php_applying" == true ]]; then
    # A failed or interrupted create may already have changed containers, so mark the existing state pending first.
    # On the first apply, use the attempted values since no previous applied state exists.
    php_marked_state_file="$(mktemp "$php_dir/.applied.XXXXXX")"
    if [[ -f "$php_applied_ini_file" ]]; then
        php_previous_state_file="$php_state_file"
    else
        php_previous_state_file="$php_pending_state_file"
    fi
    if ! jq '.partial = true' "$php_previous_state_file" >"$php_marked_state_file"; then
        rm -f "$php_marked_state_file"
        exit 1
    fi
    mv -f "$php_marked_state_file" "$php_state_file"

    # Create only the requested services; attached commands may not exit for a long time.
    mapfile -t compose_create_args < <(wpr_compose_create_args "$@")
    run_docker_compose "${compose_base_args[@]}" "${compose_create_args[@]}"

    # A service selection or profile cannot establish that every container received the new configuration.
    php_partial=false
    compose_seen_up=false
    compose_skip_global=false
    for compose_arg in "${compose_create_args[@]}"; do
        if [[ "$compose_seen_up" == false ]]; then
            if [[ "$compose_skip_global" == true ]]; then
                compose_skip_global=false
                continue
            fi
            case "$compose_arg" in
                --profile)
                    php_partial=true
                    compose_skip_global=true
                    ;;
                --profile=*) php_partial=true ;;
                -f | --file | -p | --project-name | --project-directory | --env-file | --ansi | \
                    --progress | --parallel) compose_skip_global=true ;;
                up) compose_seen_up=true ;;
            esac
        else
            case "$compose_arg" in
                --no-deps) php_partial=true ;;
                --pull | --scale) compose_skip_value=true ;;
                -*) ;;
                *)
                    if [[ "${compose_skip_value:-false}" == true ]]; then
                        compose_skip_value=false
                    else
                        php_partial=true
                    fi
                    ;;
            esac
        fi
    done
    [[ -n "${COMPOSE_PROFILES:-}" ]] && php_partial=true
    if [[ "$php_partial" == true ]]; then
        jq '.partial = true' "$php_pending_state_file" >"$model_file"
        mv -f "$model_file" "$php_state_file"
    else
        mv -f "$php_pending_state_file" "$php_state_file"
    fi

    prune_wpr_php_ini_files "$php_dir" "$_WPR_PROJECT_NAME" "$WPR_PHP__INI_FILE"

    # The containers were just (re)created: do not recreate them again
    compose_args=()
    for compose_arg in "$@"; do
        [[ "$compose_arg" == "--force-recreate" ]] || compose_args+=("$compose_arg")
    done
fi

run_docker_compose "${compose_base_args[@]}" "${compose_args[@]}"
