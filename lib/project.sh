# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_PROJECT_LOADED:-}" ]] && return 0
__WPR_LIB_PROJECT_LOADED=1

###
## Stop execution if the WordPress project was not identified.
##
## For commands that must be run only inside projects.
###
requires_wpr_project() {
    if [[ -z "$_WPR_PROJECT_ROOT" ]]; then
        echo "Erro: Este comando deve ser executado dentro de um projeto WP Runtime (arquivo wp-runtime.yml não encontrado)" >&2
        exit 1
    fi

    if [[ -z "$_WPR_CONFIG_FILE" ]]; then
        echo "Erro: wp-runtime.yml não encontrado no projeto" >&2
        exit 1
    elif [[ ! -f "$_WPR_CONFIG_FILE" ]]; then
        echo "Erro: \"$_WPR_CONFIG_FILE\" não existe" >&2
        exit 1
    fi
}
export -f requires_wpr_project

###
## Generate the WP Runtime image tag from the PHP and Node versions and whether SQLSRV is included.
###
generate_wpr_image_tag() {
    local php_version="${1:?A versão do PHP é obrigatório}"
    local node_version="${2:?A versão do Node é obrigatório}"
    local include_sqlsrv="${3:-false}"

    image_tag="php${php_version}-node${node_version}"

    if is_true "$include_sqlsrv"; then
        image_tag+="-sqlsrv"
    fi

    echo "$image_tag"
}
export -f generate_wpr_image_tag

load_wpr_runtime_env() {
    local config_file="${1:-}"
    local defaults_file="${2:-}"
    local php_version
    local php_fpm_template
    local node_version
    local include_sqlsrv

    requires_wpr_project

    if [[ -z "$config_file" || -z "$defaults_file" ]]; then
        echo "Uso: load_wpr_runtime_env <arquivo_configuracao> <arquivo_defaults>" >&2
        return 2
    elif [[ ! -f "$config_file" ]]; then
        echo "Arquivo de configuração não encontrado: $config_file" >&2
        return 2
    elif [[ ! -f "$defaults_file" ]]; then
        echo "Arquivo de defaults não encontrado: $defaults_file" >&2
        return 2
    fi

    php_version="$(read_wpr_merged_value '.runtime.php_version' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file")"
    php_fpm_template="$(read_wpr_merged_value '.runtime.php_fpm_template' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file")"
    node_version="$(read_wpr_merged_value '.runtime.node_version' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file")"
    include_sqlsrv="$(read_wpr_merged_value '.runtime.include_sqlsrv' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file" 'false')"

    export WPR_RUNTIME__PHP_VERSION="$php_version"
    export WPR_RUNTIME__PHP_FPM_TEMPLATE="$php_fpm_template"
    export WPR_RUNTIME__NODE_VERSION="$node_version"
    export WPR_RUNTIME__INCLUDE_SQLSRV="$include_sqlsrv"

    if [[ -z "${WPR_RUNTIME__IMAGE_TAG:-}" ]]; then
        export WPR_RUNTIME__IMAGE_TAG="$(generate_wpr_image_tag "$php_version" "$node_version" "$include_sqlsrv")"
    fi
}
export -f load_wpr_runtime_env
