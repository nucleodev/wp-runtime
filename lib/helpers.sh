#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_HELPERS_LOADED:-}" ]] && return 0
__WPR_LIB_HELPERS_LOADED=1

###
## Check whether a value is true
###
is_true() {
    local value="${1,,}"
    local if_true="${2:-}"
    local if_false="${3:-}"

    if [[ "$value" =~ ^(true|yes|y|sim|si|s|1|ok|on)$ ]]; then
        if [[ -n "$if_true" ]]; then
            echo "$if_true"
        fi
        return 0
    fi

    if [[ -n "$if_false" ]]; then
        echo "$if_false"
    fi
    return 1
}
export -f is_true

trim() {
    local value="$1"
    local extglob_state

    extglob_state="$(shopt -p extglob || true)"
    shopt -s extglob

    value="${value##+([[:space:]])}"
    value="${value%%+([[:space:]])}"

    eval "$extglob_state"

    printf '%s' "$value"
}
export -f trim

###
## Check whether a version
###
version_compare() {
    local left_version="${1:-}"
    local operator="${2:-}"
    local right_version="${3:-}"
    local comparison

    if [[ -z "$left_version" || -z "$operator" || -z "$right_version" ]]; then
        echo "Uso: version_compare <versão> '<operador>' <versão>" >&2
        echo "Operadores aceitos: >, <, >=, <=, ==, !=" >&2
        return 2
    fi

    # Remove optional leading "v".
    left_version="${left_version#v}"
    right_version="${right_version#v}"

    # Remove build metadata.
    # Example: 2.30.2+build.1 -> 2.30.2
    left_version="${left_version%%+*}"
    right_version="${right_version%%+*}"

    if [[ "$left_version" == "$right_version" ]]; then
        comparison=0
    elif [[ "$(printf '%s\n%s\n' "$left_version" "$right_version" | sort -V | head -n 1)" == "$left_version" ]]; then
        comparison=-1
    else
        comparison=1
    fi

    case "$operator" in
        ">")
            [[ "$comparison" -gt 0 ]]
            ;;
        "<")
            [[ "$comparison" -lt 0 ]]
            ;;
        ">=")
            [[ "$comparison" -ge 0 ]]
            ;;
        "<=")
            [[ "$comparison" -le 0 ]]
            ;;
        "==" | "=")
            [[ "$comparison" -eq 0 ]]
            ;;
        "!=")
            [[ "$comparison" -ne 0 ]]
            ;;
        *)
            echo "Operador inválido: $operator" >&2
            echo "Operadores aceitos: >, <, >=, <=, ==, !=" >&2
            return 2
            ;;
    esac
}
export -f version_compare

###
## Ensure a dependency exists on the system
###
check_dependency() {
    local dependency_name="$1"
    local install_hint="${2:-}"
    local exit_on_missing="${3:-}"

    if command -v "$dependency_name" >/dev/null 2>&1; then
        return 0
    fi

    echo "Erro: Dependência \"$dependency_name\" não encontrada." >&2
    if [[ -n "$install_hint" ]]; then
        echo "Instale com: $install_hint" >&2
    fi

    if is_true "$exit_on_missing" || [[ "$exit_on_missing" == "exit" ]]; then
        exit 127
    fi

    return 127
}
export -f check_dependency

###
## Convert an internal YAML path into a variable name.
##
## Comportamento:
## - Use "_" to separate words within a key.
## - Use "__" to separate YAML levels.
##
## Exemplos:
##   ".image_tag" com prefixo "WPR_" resulta em "WPR_IMAGE__TAG".
##   ".image.tag" com prefixo "WPR_" resulta em "WPR_IMAGE__TAG".
##   ".image.php_version" com prefixo "WPR_" resulta em "WPR_IMAGE__PHP_VERSION".
###
yaml_path_to_env_name() {
    local yaml_path="${1:-}"
    local prefix="${2:-}"
    local path_without_root
    local variable_name=""
    local path_part
    local normalized_part
    local path_parts

    # Remove the leading dot, if present.
    path_without_root="${yaml_path#.}"

    # Convert index accesses to path components.
    # Example: items[0].name -> items.0.name
    path_without_root="$(printf '%s' "$path_without_root" \
        | sed -E 's/\[([^]]+)\]/.\1/g')"

    IFS='.' read -r -a path_parts <<<"$path_without_root"

    for path_part in "${path_parts[@]}"; do
        [[ -z "$path_part" ]] && continue

        # Replace every non-alphanumeric character with an underscore.
        normalized_part="$(printf '%s' "$path_part" \
            | sed -E 's/[^a-zA-Z0-9]+/_/g; s/^_+//; s/_+$//')"

        [[ -z "$normalized_part" ]] && continue

        if [[ -z "$variable_name" ]]; then
            variable_name="${normalized_part^^}"
        else
            variable_name="${variable_name}__${normalized_part^^}"
        fi
    done

    printf '%s' "${prefix}${variable_name}"
}
export -f yaml_path_to_env_name
