#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_MANIFEST_LOADED:-}" ]] && return 0
__WPR_LIB_MANIFEST_LOADED=1

get_wpr_config_path_for_root() {
    local project_root="${1:-}"

    if [[ -z "$project_root" ]]; then
        return 1
    elif [[ -f "$project_root/wp-runtime.yml" ]]; then
        printf '%s\n' "$project_root/wp-runtime.yml"
        return 0
    elif [[ -f "$project_root/wp-runtime.yaml" ]]; then
        printf '%s\n' "$project_root/wp-runtime.yaml"
        return 0
    fi

    return 1
}
export -f get_wpr_config_path_for_root

get_wpr_override_config_path_for_root() {
    local project_root="${1:-}"

    if [[ -z "$project_root" ]]; then
        return 1
    elif [[ -f "$project_root/wp-runtime.override.yml" ]]; then
        printf '%s\n' "$project_root/wp-runtime.override.yml"
        return 0
    elif [[ -f "$project_root/wp-runtime.override.yaml" ]]; then
        printf '%s\n' "$project_root/wp-runtime.override.yaml"
        return 0
    fi

    return 1
}
export -f get_wpr_override_config_path_for_root

resolve_wpr_path() {
    local base_dir="${1:-}"
    local target_path="${2:-}"

    if [[ -z "$base_dir" || -z "$target_path" ]]; then
        echo "Uso: resolve_wpr_path <base_dir> <target_path>" >&2
        return 2
    elif [[ "$target_path" == /* ]]; then
        realpath -m "$target_path"
        return 0
    fi

    realpath -m "$base_dir/$target_path"
}
export -f resolve_wpr_path

prepare_wpr_host_paths() {
    local manifest_path="${1:-}"
    local project_path

    if [[ -z "$manifest_path" || ! -f "$manifest_path" ]]; then
        echo "Manifesto do wp-runtime não encontrado: $manifest_path" >&2
        return 2
    fi

    while IFS= read -r project_path; do
        [[ -z "$project_path" ]] && continue
        mkdir -p "$project_path"
    done < <(jq -r '
        . as $manifest
        | [
            $manifest.paths.wordpress_root_dir,
            $manifest.paths.mariadb_data_dir,
            $manifest.paths.ssl_dir,
            $manifest.paths.npm_cache_dir,
            $manifest.paths.yarn_cache_dir,
            $manifest.paths.composer_cache_dir,
            $manifest.paths.corepack_cache_dir,
            ($manifest.paths.wordpress_root_dir + "/wp-content/uploads")
        ]
        + (([ $manifest.active_project ] + $manifest.mapped_projects) | map(.host_path + "/.wp-runtime"))
        + (
            ([ $manifest.active_project ] + $manifest.mapped_projects)
            | map(select(.container_path | startswith("/var/www/html/")))
            | map($manifest.paths.wordpress_root_dir + (.container_path | sub("^/var/www/html"; "")))
        )
        | unique
        | .[]
    ' "$manifest_path")
}
export -f prepare_wpr_host_paths

build_wpr_services_payload_json() {
    local manifest_path="${1:-}"

    if [[ -z "$manifest_path" || ! -f "$manifest_path" ]]; then
        echo "Manifesto do wp-runtime não encontrado: $manifest_path" >&2
        return 2
    fi

    jq -c '
        .services
        | map(select(.autostart == true))
        | map({
            workdir: .working_dir_container,
            command: .command
        })
    ' "$manifest_path"
}
export -f build_wpr_services_payload_json

build_wpr_model_file() {
    local output_file="${1:-}"

    if [[ -z "$output_file" ]]; then
        echo "Uso: build_wpr_model_file <arquivo_saida>" >&2
        return 2
    fi

    write_wpr_manifest \
        "$_WPR_PROJECT_ROOT" \
        "$_WPR_CONFIG_FILE" \
        "${_WPR_CONFIG_OVERRIDE_FILE:-}" \
        "$_WPR_DEFAULT_CONFIG_FILE" \
        "$output_file"
}
export -f build_wpr_model_file

read_wpr_value() {
    local yaml_path="${1:-}"
    local config_file="${2:-}"
    local defaults_file="${3:-}"
    local fallback="${4-}"
    local value="__WPR_NULL__"

    if [[ -z "$yaml_path" || -z "$config_file" ]]; then
        echo "Uso: read_wpr_value <caminho_yml> <arquivo_configuracao> [arquivo_defaults] [fallback]" >&2
        return 2
    fi

    if [[ -f "$config_file" ]]; then
        value="$(yq -r "$yaml_path // \"__WPR_NULL__\"" "$config_file")"
    fi

    if [[ "$value" == "__WPR_NULL__" ]] && [[ -n "$defaults_file" && -f "$defaults_file" ]]; then
        value="$(yq -r "$yaml_path // \"__WPR_NULL__\"" "$defaults_file")"
    fi

    if [[ "$value" == "__WPR_NULL__" ]]; then
        value="$fallback"
    fi

    printf '%s\n' "$value"
}
export -f read_wpr_value

read_wpr_json() {
    local yaml_path="${1:-}"
    local config_file="${2:-}"
    local defaults_file="${3:-}"
    local fallback_json="${4:-null}"
    local json_value="null"

    if [[ -z "$yaml_path" || -z "$config_file" ]]; then
        echo "Uso: read_wpr_json <caminho_yml> <arquivo_configuracao> [arquivo_defaults] [fallback_json]" >&2
        return 2
    fi

    if [[ -f "$config_file" ]]; then
        json_value="$(yq -o=json "$yaml_path // null" "$config_file")"
    fi

    if [[ "$json_value" == "null" ]] && [[ -n "$defaults_file" && -f "$defaults_file" ]]; then
        json_value="$(yq -o=json "$yaml_path // null" "$defaults_file")"
    fi

    if [[ "$json_value" == "null" ]]; then
        json_value="$fallback_json"
    fi

    printf '%s\n' "$json_value"
}
export -f read_wpr_json

read_wpr_merged_json() {
    local yaml_path="${1:-}"
    local config_file="${2:-}"
    local override_file="${3:-}"
    local defaults_file="${4:-}"
    local fallback_json="${5:-null}"
    local json_value="null"

    if [[ -z "$yaml_path" || -z "$config_file" ]]; then
        echo "Uso: read_wpr_merged_json <caminho_yml> <arquivo_configuracao> [arquivo_override] [arquivo_defaults] [fallback_json]" >&2
        return 2
    fi

    if [[ -f "$config_file" && -f "$override_file" ]]; then
        json_value="$(yq eval-all -o=json "select(fileIndex == 0) * select(fileIndex == 1) | $yaml_path // null" "$config_file" "$override_file")"
    elif [[ -f "$config_file" ]]; then
        json_value="$(yq -o=json "$yaml_path // null" "$config_file")"
    fi

    if [[ "$json_value" == "null" ]] && [[ -n "$defaults_file" && -f "$defaults_file" ]]; then
        json_value="$(yq -o=json "$yaml_path // null" "$defaults_file")"
    fi

    if [[ "$json_value" == "null" ]]; then
        json_value="$fallback_json"
    fi

    printf '%s\n' "$json_value"
}
export -f read_wpr_merged_json

read_wpr_merged_value() {
    local yaml_path="${1:-}"
    local config_file="${2:-}"
    local override_file="${3:-}"
    local defaults_file="${4:-}"
    local fallback="${5-}"
    local value="__WPR_NULL__"

    if [[ -z "$yaml_path" || -z "$config_file" ]]; then
        echo "Uso: read_wpr_merged_value <caminho_yml> <arquivo_configuracao> [arquivo_override] [arquivo_defaults] [fallback]" >&2
        return 2
    fi

    if [[ -f "$config_file" && -f "$override_file" ]]; then
        value="$(yq eval-all -r "select(fileIndex == 0) * select(fileIndex == 1) | $yaml_path // \"__WPR_NULL__\"" "$config_file" "$override_file")"
    elif [[ -f "$config_file" ]]; then
        value="$(yq -r "$yaml_path // \"__WPR_NULL__\"" "$config_file")"
    fi

    if [[ "$value" == "__WPR_NULL__" ]] && [[ -n "$defaults_file" && -f "$defaults_file" ]]; then
        value="$(yq -r "$yaml_path // \"__WPR_NULL__\"" "$defaults_file")"
    fi

    if [[ "$value" == "__WPR_NULL__" ]]; then
        value="$fallback"
    fi

    printf '%s\n' "$value"
}
export -f read_wpr_merged_value

build_wpr_effective_config_json() {
    local config_file="${1:-}"
    local override_file="${2:-}"

    if [[ -z "$config_file" ]]; then
        echo "Uso: build_wpr_effective_config_json <arquivo_configuracao> [arquivo_override]" >&2
        return 2
    elif [[ -f "$config_file" && -f "$override_file" ]]; then
        yq eval-all -o=json 'select(fileIndex == 0) * select(fileIndex == 1)' "$config_file" "$override_file"
    elif [[ -f "$config_file" ]]; then
        yq -o=json '.' "$config_file"
    else
        printf '{}\n'
    fi
}
export -f build_wpr_effective_config_json

get_wpr_project_name() {
    local config_file="${1:-}"
    local override_file="${2:-}"
    local default_name="${3:-}"
    local slug=""

    if [[ -n "$config_file" && -f "$config_file" ]]; then
        slug="$(read_wpr_merged_value '.project.slug' "$config_file" "$override_file" "" '')"
    fi

    if [[ -n "$slug" ]]; then
        printf '%s\n' "$slug"
    else
        printf '%s\n' "$default_name"
    fi
}
export -f get_wpr_project_name

get_wpr_container_path() {
    local project_kind="${1:-}"
    local project_slug="${2:-}"

    case "$project_kind" in
        theme)
            printf '/var/www/html/wp-content/themes/%s\n' "$project_slug"
            ;;
        plugin)
            printf '/var/www/html/wp-content/plugins/%s\n' "$project_slug"
            ;;
        package)
            printf '/var/www/packages/%s\n' "$project_slug"
            ;;
        *)
            echo "Tipo de projeto inválido: $project_kind" >&2
            return 1
            ;;
    esac
}
export -f get_wpr_container_path

detect_package_manager() {
    local project_root="${1:-}"
    local package_file="$project_root/package.json"
    local package_manager=""

    if [[ -f "$package_file" ]]; then
        package_manager="$(jq -r '.packageManager // ""' "$package_file" 2>/dev/null || true)"
        package_manager="${package_manager%%@*}"
    fi

    if [[ "$package_manager" =~ ^(npm|pnpm|yarn)$ ]]; then
        printf '%s\n' "$package_manager"
    elif [[ -f "$project_root/pnpm-lock.yaml" ]]; then
        printf 'pnpm\n'
    elif [[ -f "$project_root/yarn.lock" ]]; then
        printf 'yarn\n'
    else
        printf 'npm\n'
    fi
}
export -f detect_package_manager

build_script_command() {
    local package_manager="${1:-}"
    local script_name="${2:-}"

    case "$package_manager" in
        yarn)
            printf 'yarn %s\n' "$script_name"
            ;;
        pnpm)
            printf 'pnpm run %s\n' "$script_name"
            ;;
        *)
            printf 'npm run %s\n' "$script_name"
            ;;
    esac
}
export -f build_script_command

resolve_project_services_json() {
    local project_name="${1:-}"
    local project_kind="${2:-}"
    local project_role="${3:-}"
    local project_host_path="${4:-}"
    local project_container_path="${5:-}"
    local config_file="${6:-}"
    local override_file="${7:-}"
    local defaults_file="${8:-}"
    local source_prefix="${9:-active}"
    local import_mode="${10:-auto}"
    local detect_enabled="${11:-true}"
    local detect_priority_json="${12:-[\"dev\",\"watch\",\"start\"]}"
    local services_json='[]'
    local dev_command=""
    local package_file
    local inferred_script=""
    local package_manager

    if [[ "$import_mode" == "none" ]]; then
        jq -cn '{dev_source: "none", services: []}'
        return 0
    fi

    if [[ -n "$config_file" && -f "$config_file" ]]; then
        services_json="$(read_wpr_merged_json '.dev.services' "$config_file" "$override_file" "$defaults_file" '[]' | jq -c \
            --arg project_name "$project_name" \
            --arg project_kind "$project_kind" \
            --arg project_role "$project_role" \
            --arg project_host_path "$project_host_path" \
            --arg project_container_path "$project_container_path" \
            --arg source "${source_prefix}-config" '
            map({
                project: $project_name,
                project_kind: $project_kind,
                project_role: $project_role,
                project_host_path: $project_host_path,
                project_container_path: $project_container_path,
                name: (.name // "default"),
                command: .command,
                relative_working_dir: ((.working_dir // ".") | gsub("^\\./"; "") | if . == "" then "." else . end),
                autostart: (.autostart // true),
                source: $source
            })
            | map(select(.command != null and .command != ""))
            | map(. + {
                working_dir_host: (if .relative_working_dir == "." then .project_host_path else (.project_host_path + "/" + .relative_working_dir) end),
                working_dir_container: (if .relative_working_dir == "." then .project_container_path else (.project_container_path + "/" + .relative_working_dir) end)
            })')"

        if [[ "$(jq 'length' <<<"$services_json")" -gt 0 ]]; then
            jq -cn --arg source "${source_prefix}-config" --argjson services "$services_json" '{dev_source: $source, services: $services}'
            return 0
        fi

        dev_command="$(read_wpr_merged_value '.dev.command' "$config_file" "$override_file" "$defaults_file" '')"
        if [[ -n "$dev_command" ]]; then
            services_json="$(jq -cn \
                --arg project_name "$project_name" \
                --arg project_kind "$project_kind" \
                --arg project_role "$project_role" \
                --arg project_host_path "$project_host_path" \
                --arg project_container_path "$project_container_path" \
                --arg command "$dev_command" \
                --arg source "${source_prefix}-config" '
                [
                    {
                        project: $project_name,
                        project_kind: $project_kind,
                        project_role: $project_role,
                        project_host_path: $project_host_path,
                        project_container_path: $project_container_path,
                        name: "default",
                        command: $command,
                        relative_working_dir: ".",
                        working_dir_host: $project_host_path,
                        working_dir_container: $project_container_path,
                        autostart: true,
                        source: $source
                    }
                ]')"

            jq -cn --arg source "${source_prefix}-config" --argjson services "$services_json" '{dev_source: $source, services: $services}'
            return 0
        fi
    fi

    if ! is_true "$detect_enabled"; then
        jq -cn '{dev_source: "none", services: []}'
        return 0
    fi

    package_file="$project_host_path/package.json"
    if [[ ! -f "$package_file" ]]; then
        jq -cn '{dev_source: "none", services: []}'
        return 0
    fi

    inferred_script="$(jq -r --argjson priorities "$detect_priority_json" '
        [ $priorities[] | select(. as $script | (.scripts[$script] // empty)) ][0] // ""
    ' "$package_file" 2>/dev/null || true)"

    if [[ -z "$inferred_script" ]]; then
        jq -cn '{dev_source: "none", services: []}'
        return 0
    fi

    package_manager="$(detect_package_manager "$project_host_path")"
    services_json="$(jq -cn \
        --arg project_name "$project_name" \
        --arg project_kind "$project_kind" \
        --arg project_role "$project_role" \
        --arg project_host_path "$project_host_path" \
        --arg project_container_path "$project_container_path" \
        --arg script_name "$inferred_script" \
        --arg command "$(build_script_command "$package_manager" "$inferred_script")" '
        [
            {
                project: $project_name,
                project_kind: $project_kind,
                project_role: $project_role,
                project_host_path: $project_host_path,
                project_container_path: $project_container_path,
                name: $script_name,
                command: $command,
                relative_working_dir: ".",
                working_dir_host: $project_host_path,
                working_dir_container: $project_container_path,
                autostart: true,
                source: "inferred"
            }
        ]')"

    jq -cn --argjson services "$services_json" '{dev_source: "inferred", services: $services}'
}
export -f resolve_project_services_json

write_wpr_manifest() {
    local project_root="${1:-}"
    local config_file="${2:-}"
    local override_file="${3:-}"
    local defaults_file="${4:-}"
    local output_file="${5:-}"
    local config_dir
    local project_kind
    local project_slug
    local project_name
    local project_container_path
    local wordpress_root_dir
    local mariadb_data_dir
    local ssl_dir
    local npm_cache_dir
    local yarn_cache_dir
    local composer_cache_dir
    local corepack_cache_dir
    local detect_enabled
    local detect_priority_json
    local runtime_json
    local wordpress_json
    local webserver_json
    local mariadb_json
    local active_services_payload
    local active_services_json
    local active_project_json
    local mapped_projects_file
    local services_file
    local mapped_projects_json
    local all_services_json
    local mapping_file
    local mapping_kind
    local mapped_kind
    local mapping_name
    local mapping_path
    local mapping_import_mode
    local mapped_host_path
    local mapped_container_path
    local mapped_config_file
    local mapped_override_config_file
    local mapped_has_config
    local mapped_has_override
    local mapped_services_payload
    local mapped_services_json
    local mapped_dev_source
    local mapped_project_json
    local php_resolved_json
    local php_messages_file
    local php_messages
    local php_status

    if [[ -z "$project_root" || -z "$config_file" || -z "$defaults_file" || -z "$output_file" ]]; then
        echo "Uso: write_wpr_manifest <project_root> <config_file> [override_file] <defaults_file> <output_file>" >&2
        return 2
    elif [[ ! -f "$config_file" ]]; then
        echo "Arquivo de configuração não encontrado: $config_file" >&2
        return 2
    elif [[ ! -f "$defaults_file" ]]; then
        echo "Arquivo de defaults não encontrado: $defaults_file" >&2
        return 2
    fi

    php_messages_file="$(mktemp)"
    php_status=0
    php_resolved_json="$(
        resolve_wpr_php_json "$config_file" "$override_file" "$defaults_file" 2>"$php_messages_file"
    )" || php_status=$?
    php_messages="$(<"$php_messages_file")"
    rm -f "$php_messages_file"

    # Commands such as up and down build the model and then call docker:compose, which builds it again from the same
    # files: PHP errors and warnings are reported only by the first build.
    if [[ -n "$php_messages" ]] && ! is_true "${_WPR_PHP_CONFIG_REPORTED:-}" \
        && { [[ "$php_status" -eq 0 ]] || ! is_true "${_WPR_PHP_ERRORS_IN_MODEL:-}"; }; then
        printf '%s\n' "$php_messages" >&2
    fi

    if [[ "$php_status" -ne 0 ]]; then
        # Commands that do not apply the PHP configuration (wpr down, projects:list, docker:compose stop, ps, exec,
        # ...) must still work with an invalid one; the model records the error and falls back to the defaults
        if ! is_true "${_WPR_IGNORE_INVALID_PHP_CONFIG:-}"; then
            return 1
        fi

        if ! is_true "${_WPR_PHP_CONFIG_REPORTED:-}" && ! is_true "${_WPR_PHP_ERRORS_IN_MODEL:-}"; then
            echo "Warning: invalid PHP configuration ignored by this command;" \
                "fix it and run wpr up to apply PHP changes." >&2
        fi
        php_resolved_json="$(resolve_wpr_php_json "" "" "$defaults_file" 2>/dev/null)" || return 1
        php_resolved_json="$(jq -c --arg error "$php_messages" '.error = $error' <<<"$php_resolved_json")"
    fi
    export _WPR_PHP_CONFIG_REPORTED=1

    config_dir="$(dirname "$config_file")"
    project_kind="$(read_wpr_merged_value '.project.kind' "$config_file" "$override_file" "" '')"
    project_slug="$(read_wpr_merged_value '.project.slug' "$config_file" "$override_file" "" '')"

    if [[ -z "$project_kind" || -z "$project_slug" ]]; then
        echo "As chaves project.kind e project.slug são obrigatórias em $config_file" >&2
        return 1
    fi

    project_name="$(get_wpr_project_name "$config_file" "$override_file" "$project_slug")"
    project_container_path="$(get_wpr_container_path "$project_kind" "$project_slug")"

    wordpress_root_dir="$(resolve_wpr_path "$config_dir" "$(read_wpr_merged_value '.path_mappings.wordpress_root_dir' "$config_file" "$override_file" "$defaults_file" './.wp-runtime/wordpress')")"
    mariadb_data_dir="$(resolve_wpr_path "$config_dir" "$(read_wpr_merged_value '.path_mappings.mariadb_data_dir' "$config_file" "$override_file" "$defaults_file" './.wp-runtime/mariadb')")"
    ssl_dir="$(resolve_wpr_path "$config_dir" "$(read_wpr_merged_value '.path_mappings.ssl_dir' "$config_file" "$override_file" "$defaults_file" './.wp-runtime/ssl')")"

    npm_cache_dir="$(resolve_wpr_path "$config_dir" "$(read_wpr_merged_value '.path_mappings.npm_cache_dir' "$config_file" "$override_file" "$defaults_file" './.wp-runtime/home/npm')")"
    yarn_cache_dir="$(resolve_wpr_path "$config_dir" "$(read_wpr_merged_value '.path_mappings.yarn_cache_dir' "$config_file" "$override_file" "$defaults_file" './.wp-runtime/home/yarn/berry')")"
    composer_cache_dir="$(resolve_wpr_path "$config_dir" "$(read_wpr_merged_value '.path_mappings.composer_cache_dir' "$config_file" "$override_file" "$defaults_file" './.wp-runtime/home/composer/cache')")"
    corepack_cache_dir="$(resolve_wpr_path "$config_dir" "$(read_wpr_merged_value '.path_mappings.corepack_cache_dir' "$config_file" "$override_file" "$defaults_file" './.wp-runtime/home/node/corepack')")"

    detect_enabled="$(read_wpr_merged_value '.dev.detect.enabled' "$config_file" "$override_file" "$defaults_file" 'true')"
    detect_priority_json="$(read_wpr_merged_json '.dev.detect.scripts_priority' "$config_file" "$override_file" "$defaults_file" '["dev","watch","start"]')"

    runtime_json="$(jq -cn \
        --arg php_version "$(read_wpr_merged_value '.runtime.php_version' "$config_file" "$override_file" "$defaults_file")" \
        --arg node_version "$(read_wpr_merged_value '.runtime.node_version' "$config_file" "$override_file" "$defaults_file")" \
        --arg include_sqlsrv "$(read_wpr_merged_value '.runtime.include_sqlsrv' "$config_file" "$override_file" "$defaults_file" 'false')" '
        {
            php_version: $php_version,
            node_version: $node_version,
            include_sqlsrv: ($include_sqlsrv | test("^(true|yes|y|sim|si|s|1|ok|on)$"; "i"))
        }')"

    wordpress_json="$(jq -cn \
        --arg debug "$(read_wpr_merged_value '.wordpress.debug' "$config_file" "$override_file" "$defaults_file" 'true')" \
        --arg environment_type "$(read_wpr_merged_value '.wordpress.environment_type' "$config_file" "$override_file" "$defaults_file" 'development')" \
        --arg db_user "$(read_wpr_merged_value '.wordpress.db_user' "$config_file" "$override_file" "$defaults_file")" \
        --arg db_password "$(read_wpr_merged_value '.wordpress.db_password' "$config_file" "$override_file" "$defaults_file")" \
        --arg db_name "$(read_wpr_merged_value '.wordpress.db_name' "$config_file" "$override_file" "$defaults_file")" \
        --arg db_charset "$(read_wpr_merged_value '.wordpress.db_charset' "$config_file" "$override_file" "$defaults_file")" \
        --arg table_prefix "$(read_wpr_merged_value '.wordpress.table_prefix' "$config_file" "$override_file" "$defaults_file")" '
        {
            debug: ($debug | test("^(true|yes|y|sim|si|s|1|ok|on)$"; "i")),
            environment_type: $environment_type,
            db_user: $db_user,
            db_password: $db_password,
            db_name: $db_name,
            db_charset: $db_charset,
            table_prefix: $table_prefix
        }')"

    webserver_json="$(jq -cn \
        --arg hostname "$(read_wpr_merged_value '.webserver.hostname' "$config_file" "$override_file" "$defaults_file" 'localhost')" \
        --arg port "$(read_wpr_merged_value '.webserver.port' "$config_file" "$override_file" "$defaults_file")" \
        --arg port_ssl "$(read_wpr_merged_value '.webserver.port_ssl' "$config_file" "$override_file" "$defaults_file")" '
        {
            hostname: $hostname,
            port: ($port | tonumber),
            port_ssl: ($port_ssl | tonumber)
        }')"

    mariadb_json="$(jq -cn \
        --arg version "$(read_wpr_merged_value '.mariadb.version' "$config_file" "$override_file" "$defaults_file")" \
        --arg port "$(read_wpr_merged_value '.mariadb.port' "$config_file" "$override_file" "$defaults_file")" \
        --arg root_password "$(read_wpr_merged_value '.mariadb.root_password' "$config_file" "$override_file" "$defaults_file")" '
        {
            version: $version,
            port: ($port | tonumber),
            root_password: $root_password
        }')"

    active_services_payload="$(resolve_project_services_json \
        "$project_name" \
        "$project_kind" \
        "active" \
        "$project_root" \
        "$project_container_path" \
        "$config_file" \
        "$override_file" \
        "$defaults_file" \
        "active" \
        "auto" \
        "$detect_enabled" \
        "$detect_priority_json")"
    active_services_json="$(jq -c '.services' <<<"$active_services_payload")"

    active_project_json="$(jq -cn \
        --arg role "active" \
        --arg name "$project_name" \
        --arg kind "$project_kind" \
        --arg slug "$project_slug" \
        --arg host_path "$project_root" \
        --arg container_path "$project_container_path" \
        --arg config_file "$config_file" \
        --arg override_config_file "$override_file" \
        --arg dev_source "$(jq -r '.dev_source' <<<"$active_services_payload")" \
        --argjson has_wp_runtime_override_yml "$(if [[ -n "$override_file" ]]; then printf 'true'; else printf 'false'; fi)" \
        --argjson services "$active_services_json" '
        {
            role: $role,
            name: $name,
            kind: $kind,
            slug: $slug,
            host_path: $host_path,
            container_path: $container_path,
            config_file: $config_file,
            override_config_file: (if $override_config_file == "" then null else $override_config_file end),
            has_wp_runtime_yml: true,
            has_wp_runtime_override_yml: $has_wp_runtime_override_yml,
            dev_source: $dev_source,
            services: $services
        }')"

    mapped_projects_file="$(mktemp)"
    services_file="$(mktemp)"

    jq -c '.[]' <<<"$active_services_json" >"$services_file"

    mapping_file="$(mktemp)"
    read_wpr_merged_json '.path_mappings' "$config_file" "$override_file" "$defaults_file" '{}' | jq -r '
        . as $pathMappings
        | ["themes", "plugins", "packages"][] as $mappingKind
        | ($pathMappings[$mappingKind] // {})
        | to_entries[]?
        | [
            $mappingKind,
            .key,
            ((.value.path // .value) | tostring),
            ((.value.dev.import // "auto") | tostring)
          ]
        | @tsv
    ' >"$mapping_file"

    while IFS=$'\t' read -r mapping_kind mapping_name mapping_path mapping_import_mode; do
        [[ -z "$mapping_kind" || -z "$mapping_name" || -z "$mapping_path" ]] && continue

        case "$mapping_kind" in
            themes) mapped_kind="theme" ;;
            plugins) mapped_kind="plugin" ;;
            packages) mapped_kind="package" ;;
        esac

        mapped_host_path="$(resolve_wpr_path "$config_dir" "$mapping_path")"
        mapped_container_path="$(get_wpr_container_path "$mapped_kind" "$mapping_name")"
        mapped_config_file="$(get_wpr_config_path_for_root "$mapped_host_path" || true)"
        mapped_override_config_file="$(get_wpr_override_config_path_for_root "$mapped_host_path" || true)"
        mapped_has_config=false
        mapped_has_override=false

        if [[ -n "$mapped_config_file" ]]; then
            mapped_has_config=true
        fi

        if [[ -n "$mapped_override_config_file" ]]; then
            mapped_has_override=true
        fi

        mapped_services_payload="$(resolve_project_services_json \
            "$mapping_name" \
            "$mapped_kind" \
            "mapped" \
            "$mapped_host_path" \
            "$mapped_container_path" \
            "$mapped_config_file" \
            "$mapped_override_config_file" \
            "$defaults_file" \
            "mapped" \
            "$mapping_import_mode" \
            "$detect_enabled" \
            "$detect_priority_json")"
        mapped_services_json="$(jq -c '.services' <<<"$mapped_services_payload")"
        mapped_dev_source="$(jq -r '.dev_source' <<<"$mapped_services_payload")"

        mapped_project_json="$(jq -cn \
            --arg role "mapped" \
            --arg name "$mapping_name" \
            --arg kind "$mapped_kind" \
            --arg slug "$mapping_name" \
            --arg host_path "$mapped_host_path" \
            --arg container_path "$mapped_container_path" \
            --arg config_file "$mapped_config_file" \
            --arg override_config_file "$mapped_override_config_file" \
            --argjson has_wp_runtime_yml "$mapped_has_config" \
            --argjson has_wp_runtime_override_yml "$mapped_has_override" \
            --arg dev_source "$mapped_dev_source" \
            --argjson services "$mapped_services_json" '
            {
                role: $role,
                name: $name,
                kind: $kind,
                slug: $slug,
                host_path: $host_path,
                container_path: $container_path,
                config_file: (if $config_file == "" then null else $config_file end),
                override_config_file: (if $override_config_file == "" then null else $override_config_file end),
                has_wp_runtime_yml: $has_wp_runtime_yml,
                has_wp_runtime_override_yml: $has_wp_runtime_override_yml,
                dev_source: $dev_source,
                services: $services
            }')"

        printf '%s\n' "$mapped_project_json" >>"$mapped_projects_file"
        jq -c '.[]' <<<"$mapped_services_json" >>"$services_file"
    done <"$mapping_file"

    mapped_projects_json="$(jq -s '.' "$mapped_projects_file")"
    all_services_json="$(jq -s '.' "$services_file")"

    mkdir -p "$(dirname "$output_file")"

    jq -n \
        --arg generated_at "$(date -Iseconds)" \
        --arg project_root "$project_root" \
        --arg config_file "$config_file" \
        --arg override_config_file "$override_file" \
        --arg wordpress_root_dir "$wordpress_root_dir" \
        --arg mariadb_data_dir "$mariadb_data_dir" \
        --arg ssl_dir "$ssl_dir" \
        --arg npm_cache_dir "$npm_cache_dir" \
        --arg yarn_cache_dir "$yarn_cache_dir" \
        --arg composer_cache_dir "$composer_cache_dir" \
        --arg corepack_cache_dir "$corepack_cache_dir" \
        --argjson runtime "$runtime_json" \
        --argjson wordpress "$wordpress_json" \
        --argjson webserver "$webserver_json" \
        --argjson mariadb "$mariadb_json" \
        --argjson php "$php_resolved_json" \
        --argjson active_project "$active_project_json" \
        --argjson mapped_projects "$mapped_projects_json" \
        --argjson services "$all_services_json" \
        --argjson has_wp_runtime_override_yml "$(if [[ -n "$override_file" ]]; then printf 'true'; else printf 'false'; fi)" '
        {
            manifest_version: 1,
            generated_at: $generated_at,
            project_root: $project_root,
            config_file: $config_file,
            override_config_file: (if $override_config_file == "" then null else $override_config_file end),
            has_wp_runtime_override_yml: $has_wp_runtime_override_yml,
            runtime: $runtime,
            wordpress: $wordpress,
            webserver: $webserver,
            mariadb: $mariadb,
            php_effective: $php.effective,
            php_origins: $php.origins,
            # Validation error of an invalid PHP configuration ignored by the command (php_effective then holds the
            # defaults)
            php_config_error: ($php.error // null),
            nginx: $php.nginx,
            paths: {
                wordpress_root_dir: $wordpress_root_dir,
                mariadb_data_dir: $mariadb_data_dir,
                ssl_dir: $ssl_dir,
                npm_cache_dir: $npm_cache_dir,
                yarn_cache_dir: $yarn_cache_dir,
                composer_cache_dir: $composer_cache_dir,
                corepack_cache_dir: $corepack_cache_dir,
                php_dir: ($project_root + "/.wp-runtime/php")
            },
            active_project: $active_project,
            mapped_projects: $mapped_projects,
            services: $services
        }
    ' >"$output_file"

    rm -f "$mapped_projects_file" "$services_file" "$mapping_file"
}
export -f write_wpr_manifest
