# Run docker-compose with the configuration applied

requires_nw_project
load_nw_dev_runtime_env "$_NW_DEV_CONFIG_FILE" "$_NW_DEV_DEFAULT_CONFIG_FILE"
manifest_path="$(refresh_nw_dev_manifest)"
prepare_nw_dev_host_paths "$manifest_path"

export NW_DEV_RUNTIME__IMAGE_TAG="${NW_DEV_RUNTIME__IMAGE_TAG:?}"
export NW_DEV_WEBSERVER__HOSTNAME="$(jq -r '.webserver.hostname' "$manifest_path")"
export NW_DEV_WEBSERVER__PORT="$(jq -r '.webserver.port' "$manifest_path")"
export NW_DEV_WEBSERVER__PORT_SSL="$(jq -r '.webserver.port_ssl' "$manifest_path")"
export NW_DEV_WORDPRESS__DEBUG="$(jq -r '.wordpress.debug' "$manifest_path")"
export NW_DEV_WORDPRESS__ENVIRONMENT_TYPE="$(jq -r '.wordpress.environment_type' "$manifest_path")"
export NW_DEV_WORDPRESS__DB_USER="$(jq -r '.wordpress.db_user' "$manifest_path")"
export NW_DEV_WORDPRESS__DB_PASSWORD="$(jq -r '.wordpress.db_password' "$manifest_path")"
export NW_DEV_WORDPRESS__DB_NAME="$(jq -r '.wordpress.db_name' "$manifest_path")"
export NW_DEV_WORDPRESS__DB_CHARSET="$(jq -r '.wordpress.db_charset' "$manifest_path")"
export NW_DEV_WORDPRESS__TABLE_PREFIX="$(jq -r '.wordpress.table_prefix' "$manifest_path")"
export NW_DEV_MARIADB__VERSION="$(jq -r '.mariadb.version' "$manifest_path")"
export NW_DEV_MARIADB__PORT="$(jq -r '.mariadb.port' "$manifest_path")"
export NW_DEV_MARIADB__ROOT_PASSWORD="$(jq -r '.mariadb.root_password' "$manifest_path")"
export NW_DEV_ACTIVE_PROJECT__CONTAINER_PATH="$(jq -r '.active_project.container_path' "$manifest_path")"
export NW_DEV_ACTIVE_PROJECT__KIND="$(jq -r '.active_project.kind' "$manifest_path")"
export NW_DEV_MANIFEST_CONTAINER_PATH="/run/nw-dev/manifest.json"

if ! check_docker_image "$_NW_DEV_IMAGE_NAME:${NW_DEV_RUNTIME__IMAGE_TAG:?}"; then
    echo "Imagem \"$_NW_DEV_IMAGE_NAME:$NW_DEV_RUNTIME__IMAGE_TAG\" não encontrada. Executando build..."

    image_build_args=(
        image:build
        --php "${NW_DEV_RUNTIME__PHP_VERSION:?}"
        --node "${NW_DEV_RUNTIME__NODE_VERSION:?}"
        --tag-name "${NW_DEV_RUNTIME__IMAGE_TAG:?}"
    )

    if is_true "${NW_DEV_RUNTIME__INCLUDE_SQLSRV:-no}"; then
        image_build_args+=(--include-sqlsrv)
    fi

    run_nw_dev "${image_build_args[@]}"
fi

if ! check_docker_image "$_NW_DEV_IMAGE_NAME:${NW_DEV_RUNTIME__IMAGE_TAG:?}"; then
    echo "Falha ao encontrar ou construir a imagem \"$_NW_DEV_IMAGE_NAME:$NW_DEV_RUNTIME__IMAGE_TAG\"." >&2
    exit 1
fi

compose_files=()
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

# Main compose file
add_first_existing_compose_file compose_files \
    "${NW_COMPOSE_FILE:-}" \
    "${COMPOSE_FILE:-}" \
    "$_NW_DEV_PROJECT_ROOT/compose.yaml" \
    "$_NW_DEV_PROJECT_ROOT/compose.yml" \
    "$_NW_DEV_PROJECT_ROOT/docker-compose.yaml" \
    "$_NW_DEV_PROJECT_ROOT/docker-compose.yml" \
    "$_NW_DEV_DIR/templates/compose.yaml"

# Override compose file
add_first_existing_compose_file compose_override_files \
    "${NW_COMPOSE_OVERRIDE_FILE:-}" \
    "$_NW_DEV_PROJECT_ROOT/docker-compose.override.yaml" \
    "$_NW_DEV_PROJECT_ROOT/docker-compose.override.yml" \
    "$_NW_DEV_PROJECT_ROOT/compose.override.yaml" \
    "$_NW_DEV_PROJECT_ROOT/compose.override.yml" \
    || true

build_nw_dev_override() {
    local manifest_file="${1:-}"

    if [[ -z "$manifest_file" || ! -f "$manifest_file" ]]; then
        printf '{}\n'
        return 0
    fi

    jq -n \
        --slurpfile manifest "$manifest_file" \
        --arg manifest_container_path "$NW_DEV_MANIFEST_CONTAINER_PATH" \
        --arg host_manifest_path "$manifest_file" '
        ($manifest[0]) as $m |
        ($m.active_project.container_path | startswith("/var/www/html/")) as $activeInWeb |
        ($m.mapped_projects | map(select(.container_path | startswith("/var/www/html/")))) as $webMapped |
        ($m.mapped_projects | map(select(.container_path | startswith("/var/www/packages/")))) as $packageMapped |
        ([
            ($m.paths.wordpress_root_dir + ":/var/www/html"),
            ($m.paths.uploads_dir + ":/var/www/html/wp-content/uploads")
        ]
        + (if $activeInWeb then [($m.active_project.host_path + ":" + $m.active_project.container_path)] else [] end)
        + ($webMapped | map(.host_path + ":" + .container_path))) as $webVolumes |
        ([
            ($m.active_project.host_path + ":" + $m.active_project.container_path)
        ]
        + ($m.mapped_projects | map(.host_path + ":" + .container_path))
        + [($host_manifest_path + ":" + $manifest_container_path + ":ro")]) as $wordpressProjectVolumes |
        {
            services: {
                wordpress: {
                    volumes: ($webVolumes + ($packageMapped | map(.host_path + ":" + .container_path)) + $wordpressProjectVolumes | unique)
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

if [[ -n "${NW_DEV_RUNTIME__PHP_FPM_TEMPLATE:-}" && ! -f "$_NW_DEV_DIR/docker/php/fpm/${NW_DEV_RUNTIME__PHP_FPM_TEMPLATE:-}.conf" ]]; then
    echo "O template $NW_DEV_RUNTIME__PHP_FPM_TEMPLATE não foi encontrado." >&2
    echo "Opções disponíveis:" >&2
    echo "$(cd "$_NW_DEV_DIR/docker/php/fpm/" && ls -1 *.conf | sed -E "s|.conf$||")" >&2
    exit 1
fi

# Transforma os argumentos em array
declare -a compose_args
eval "compose_args=(${usage_compose_args:-})"

build_nw_dev_override "$manifest_path" \
    | run_docker_compose \
        --project-name "$_NW_DEV_PROJECT_NAME" \
        --project-directory "$_NW_DEV_PROJECT_ROOT" \
        "${compose_files[@]}" -f - "${compose_override_files[@]}" "${compose_args[@]}"
