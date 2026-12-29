#!/usr/bin/env bash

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
        echo "Error: this command must be run inside a WP Runtime project (wp-runtime.yml not found)" >&2
        exit 1
    fi

    if [[ -z "$_WPR_CONFIG_FILE" ]]; then
        echo "Error: wp-runtime.yml not found in the project" >&2
        exit 1
    elif [[ ! -f "$_WPR_CONFIG_FILE" ]]; then
        echo "Error: \"$_WPR_CONFIG_FILE\" does not exist" >&2
        exit 1
    fi
}
export -f requires_wpr_project

###
## Generate the WP Runtime image tag from the PHP and Node versions and whether SQLSRV is included.
##
## Images built by the development repository get a "-dev" suffix, so they never replace those of an installed wpr.
###
generate_wpr_image_tag() {
    local php_version="${1:?The PHP version is required}"
    local node_version="${2:?The Node version is required}"
    local include_sqlsrv="${3:-false}"

    image_tag="php${php_version}-node${node_version}"

    if is_true "$include_sqlsrv"; then
        image_tag+="-sqlsrv"
    fi

    if [[ "${_WPR_BUILD_ENVIRONMENT:-}" == "development" ]]; then
        image_tag+="-dev"
    fi

    echo "$image_tag"
}
export -f generate_wpr_image_tag

ensure_wpr_local_ssl() {
    local ssl_dir="${1:-}"
    local hostname="${2:-localhost}"
    local cert_file
    local key_file
    local -a names=()
    local openssl_names

    if [[ -z "$ssl_dir" ]]; then
        echo "Usage: ensure_wpr_local_ssl <ssl_dir> [hostname]" >&2
        return 2
    fi

    cert_file="$ssl_dir/self-signed.crt"
    key_file="$ssl_dir/self-signed.key"

    mkdir -p "$ssl_dir"

    if [[ -f "$cert_file" && -f "$key_file" ]]; then
        return 0
    fi

    rm -f "$cert_file" "$key_file"

    # The wildcard covers the subdomains of a multisite network. IP addresses have no subdomains, and clients only match
    # them against IP entries.
    names=("$hostname")
    if [[ "$hostname" =~ ^[0-9.]+$ || "$hostname" == *:* ]]; then
        openssl_names="IP:$hostname"
    else
        names+=("*.$hostname")
        openssl_names="DNS:$hostname,DNS:*.$hostname"
    fi

    if command -v mkcert >/dev/null 2>&1; then
        mkcert -cert-file "$cert_file" -key-file "$key_file" "${names[@]}" localhost 127.0.0.1 >/dev/null 2>&1
    else
        check_dependency "openssl" "your system package manager (used to generate the local SSL certificate)" "exit"

        openssl req -x509 -nodes -newkey rsa:2048 \
            -keyout "$key_file" \
            -out "$cert_file" \
            -days 3650 \
            -subj "/CN=$hostname" \
            -addext "subjectAltName=${openssl_names},DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1
    fi

    chmod 600 "$key_file"
    chmod 644 "$cert_file"
}
export -f ensure_wpr_local_ssl

load_wpr_runtime_env() {
    local config_file="${1:-}"
    local defaults_file="${2:-}"
    local php_version
    local node_version
    local include_sqlsrv
    local restart
    local timezone
    local locale

    requires_wpr_project

    if [[ -z "$config_file" || -z "$defaults_file" ]]; then
        echo "Usage: load_wpr_runtime_env <config_file> <defaults_file>" >&2
        return 2
    elif [[ ! -f "$config_file" ]]; then
        echo "Configuration file not found: $config_file" >&2
        return 2
    elif [[ ! -f "$defaults_file" ]]; then
        echo "Defaults file not found: $defaults_file" >&2
        return 2
    fi

    php_version="$(read_wpr_merged_value '.runtime.php_version' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file")"
    node_version="$(read_wpr_merged_value '.runtime.node_version' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file")"
    include_sqlsrv="$(read_wpr_merged_value '.runtime.include_sqlsrv' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file" 'false')"
    restart="$(read_wpr_merged_value '.runtime.restart' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file" 'no')"
    timezone="$(read_wpr_merged_value '.runtime.timezone' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file" 'UTC')"
    locale="$(read_wpr_merged_value '.runtime.locale' "$config_file" "${_WPR_CONFIG_OVERRIDE_FILE:-}" "$defaults_file" 'en_US.UTF-8')"

    export WPR_RUNTIME__PHP_VERSION="$php_version"
    export WPR_RUNTIME__NODE_VERSION="$node_version"
    export WPR_RUNTIME__INCLUDE_SQLSRV="$include_sqlsrv"
    export WPR_RUNTIME__RESTART="$restart"
    export WPR_RUNTIME__TIMEZONE="$timezone"
    export WPR_RUNTIME__LOCALE="$locale"

    if [[ -z "${WPR_RUNTIME__IMAGE_TAG:-}" ]]; then
        WPR_RUNTIME__IMAGE_TAG="$(generate_wpr_image_tag "$php_version" "$node_version" "$include_sqlsrv")"
        export WPR_RUNTIME__IMAGE_TAG
    fi
}
export -f load_wpr_runtime_env
