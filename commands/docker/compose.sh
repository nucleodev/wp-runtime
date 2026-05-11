# Run docker-compose with the configuration applied

load_nw_dev_configs "$_NW_DEV_CONFIG_FILE" "$_NW_DEV_DEFAULT_CONFIG_FILE"

if ! check_docker_image "$_NW_DEV_IMAGE_NAME:${NW_DEV_IMAGE__TAG:?}"; then
    echo "Imagem \"$_NW_DEV_IMAGE_NAME:$NW_DEV_IMAGE__TAG\" não encontrada. Executando build..."
    run_nw_dev image:build \
        --php-version "${NW_DEV_IMAGE__PHP_VERSION:?}" \
        --node-version "${NW_DEV_IMAGE__NODE_VERSION:?}" \
        --include-sqlsrv "${NW_DEV_IMAGE__INCLUDE_SQLSRV:?}" \
        --tag-name "${NW_DEV_IMAGE__TAG:?}"
fi

if ! check_docker_image "$_NW_DEV_IMAGE_NAME:${NW_DEV_IMAGE__TAG:?}"; then
    echo "Falha ao encontrar ou construir a imagem \"$_NW_DEV_IMAGE_NAME:$NW_DEV_IMAGE__TAG\"." >&2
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

#yaml_quote_string() {
#    local value="${1:-}"
#
#    # Escape single quotes for YAML single-quoted strings.
#    value="$(printf '%s' "$value" | sed "s/'/''/g")"
#
#    printf "'%s'" "$value"
#}
#
#append_volume_if_defined() {
#    local source_path="${1:-}"
#    local target_path="${2:-}"
#    local -n volumes_ref="$3"
#
#    if [[ -n "$source_path" ]]; then
#        volumes_ref+=("$source_path:$target_path")
#    fi
#}
#
#build_nw_dev_override() {
#    local nw_dev_file="${1:-nw-dev.yml}"
#
#    if [[ ! -f "$nw_dev_file" ]]; then
#        printf '{}\n'
#        return 0
#    fi
#
#    local wordpress_root_dir
#    local uploads_dir
#    local mariadb_data_dir
#    local theme_name
#    local theme_path
#    local plugin_name
#    local plugin_path
#    local volume
#
#    local web_volumes=()
#
#    wordpress_root_dir="$(yq e -r '.path_mappings.wordpress_root_dir // ""' "$nw_dev_file")"
#    uploads_dir="$(yq e -r '.path_mappings.uploads_dir // ""' "$nw_dev_file")"
#    mariadb_data_dir="$(yq e -r '.path_mappings.mariadb_data_dir // ""' "$nw_dev_file")"
#
#    append_volume_if_defined "$wordpress_root_dir" "/var/www/html" web_volumes
#    append_volume_if_defined "$uploads_dir" "/var/www/html/wp-content/uploads" web_volumes
#
#    while IFS=$'\t' read -r theme_name theme_path; do
#        [[ -z "$theme_name" || -z "$theme_path" ]] && continue
#
#        web_volumes+=("$theme_path:/var/www/html/wp-content/themes/$theme_name")
#    done < <(
#        yq e -r '
#            .path_mappings.themes_mappings // {}
#            | to_entries
#            | .[]
#            | .key + "\t" + .value
#        ' "$nw_dev_file"
#    )
#
#    while IFS=$'\t' read -r plugin_name plugin_path; do
#        [[ -z "$plugin_name" || -z "$plugin_path" ]] && continue
#
#        web_volumes+=("$plugin_path:/var/www/html/wp-content/plugins/$plugin_name")
#    done < <(
#        yq e -r '
#            .path_mappings.plugins_mappings // {}
#            | to_entries
#            | .[]
#            | .key + "\t" + .value
#        ' "$nw_dev_file"
#    )
#
#    if ((${#web_volumes[@]} == 0)) && [[ -z "$mariadb_data_dir" ]]; then
#        printf '{}\n'
#        return 0
#    fi
#
#    printf 'services:\n'
#
#    if ((${#web_volumes[@]} > 0)); then
#        printf '  wordpress:\n'
#        printf '    volumes:\n'
#
#        for volume in "${web_volumes[@]}"; do
#            printf '      - %s\n' "$(yaml_quote_string "$volume")"
#        done
#
#        printf '  nginx:\n'
#        printf '    volumes:\n'
#
#        for volume in "${web_volumes[@]}"; do
#            printf '      - %s\n' "$(yaml_quote_string "$volume")"
#        done
#    fi
#
#    # MariaDB
#    if [[ -n "$mariadb_data_dir" ]]; then
#        printf '  mariadb:\n'
#        printf '    volumes:\n'
#        printf '      - %s\n' "$(yaml_quote_string "$mariadb_data_dir:/var/lib/mysql")"
#    fi
#}

build_nw_dev_override() {
    local nw_dev_file="${1:-nw-dev.yml}"

    if [[ ! -f "$nw_dev_file" ]]; then
        printf '{}\n'
        return 0
    fi

    NW_DEV_CONFIG_FILE="$nw_dev_file" yq e -n -o=yaml '
        load(strenv(NW_DEV_CONFIG_FILE)) as $config |

        ($config.path_mappings // {}) as $paths |

        (
            [
                (
                    $paths.wordpress_root_dir // ""
                    | select(. != "")
                    | . + ":/var/www/html"
                ),
                (
                    $paths.uploads_dir // ""
                    | select(. != "")
                    | . + ":/var/www/html/wp-content/uploads"
                )
            ]
            +
            (
                $paths.themes_mappings // {}
                | to_entries
                | map((.value | tostring) + ":/var/www/html/wp-content/themes/" + .key)
            )
            +
            (
                $paths.plugins_mappings // {}
                | to_entries
                | map((.value | tostring) + ":/var/www/html/wp-content/plugins/" + .key)
            )
        ) as $webVolumes |

        (
            $paths.packages_mappings // {}
            | to_entries
            | map((.value | tostring) + ":/var/www/packages/" + .key)
        ) as $packageVolumes |

        ($webVolumes + $packageVolumes) as $wordpressVolumes |

        ($paths.mariadb_data_dir // "") as $mariadbDataDir |

        (
            [
                (
                    {
                        "key": "wordpress",
                        "value": {
                            "volumes": $wordpressVolumes
                        }
                    }
                    | select($wordpressVolumes | length > 0)
                ),
                (
                    {
                        "key": "nginx",
                        "value": {
                            "volumes": $webVolumes
                        }
                    }
                    | select($webVolumes | length > 0)
                ),
                (
                    {
                        "key": "mariadb",
                        "value": {
                            "volumes": [
                                $mariadbDataDir + ":/var/lib/mysql"
                            ]
                        }
                    }
                    | select($mariadbDataDir != "")
                )
            ]
            | from_entries
        ) as $services |

        (
            [{}]
            +
            (
                [
                    {
                        "services": $services
                    }
                ]
                | map(select($services | length > 0))
            )
        )
        | .[-1]
    '
}

if [[ -n "${NW_DEV_IMAGE__PHP_FPM_TEMPLATE:-}" && ! -f "$_NW_DEV_DIR/docker/php/fpm/${NW_DEV_IMAGE__PHP_FPM_TEMPLATE:-}.conf" ]]; then
    echo "O template $NW_DEV_IMAGE__PHP_FPM_TEMPLATE não foi encontrado." >&2
    echo "Opções disponíveis:" >&2
    echo "$(cd "$_NW_DEV_DIR/docker/php/fpm/" && ls -1 *.conf | sed -E "s|.conf$||")" >&2
    exit 1
fi

#build_nw_dev_override
#exit
#echo "${compose_files[*]}"
#exit

# Transforma os argumentos em array
declare -a compose_args
eval "compose_args=(${usage_compose_args:-})"

# Docker Compose loading order:
# 1. Load the default file first
# 2. Load piped configuration generated from nw-dev.yml
# 3. Load the override file, which can override the default configuration
build_nw_dev_override "$_NW_DEV_CONFIG_FILE" \
    | run_docker_compose \
        --project-name "$_NW_DEV_PROJECT_NAME" \
        --project-directory "$_NW_DEV_PROJECT_ROOT" \
        "${compose_files[@]}" -f - "${compose_override_files[@]}" "${compose_args[@]}"
