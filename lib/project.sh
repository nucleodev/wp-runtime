# Prevent the script from being loaded more than once
[[ -n "${__NW_DEV_LIB_PROJECT_LOADED:-}" ]] && return 0
__NW_DEV_LIB_PROJECT_LOADED=1

###
## Stop execution if the WordPress project was not identified.
##
## For commands that must be run only inside projects.
###
requires_nw_project() {
    if [[ -z "$_NW_DEV_PROJECT_ROOT" ]]; then
        echo "Erro: Este comando deve ser executado dentro de um projeto Legacy Runtime (arquivo nw-dev.yml não encontrado)" >&2
        exit 1
    fi

    if [[ -z "$_NW_DEV_CONFIG_FILE" ]]; then
        echo "Erro: nw-dev.yml não encontrado no projeto" >&2
        exit 1
    elif [[ ! -f "$_NW_DEV_CONFIG_FILE" ]]; then
        echo "Erro: \"$_NW_DEV_CONFIG_FILE\" não existe" >&2
        exit 1
    fi
}
export -f requires_nw_project

###
## Generate the legacy image tag from the PHP and Node versions and whether SQLSRV is included.
###
generate_nw_image_tag() {
    local php_version="${1:?A versão do PHP é obrigatório}"
    local node_version="${2:?A versão do Node é obrigatório}"
    local include_sqlsrv="${3:-false}"

    # Set the image tag based on PHP and Node versions
    image_tag="php${php_version}-node${node_version}"

    if is_true "$include_sqlsrv"; then
        image_tag+="-sqlsrv"
    fi

    echo "$image_tag"
}
export -f generate_nw_image_tag

###
## Load a required value from a YAML file into an environment variable.
##
## Comportamento:
## - Generate the variable name automatically from the YAML path.
## - The prefix is NW_DEV_.
## - If the variable already exists, preserve its current value.
## - First try loading the value from the configuration file.
## - If the value is missing, empty, or null in the configuration file,
##   try loading the value from the defaults file.
## - If the value is also missing, empty, or null in the defaults file,
##   retorna erro.
## - Export the created variable so child commands can access it.
##
## Example:
##   load_yaml_env_value '.image.php_version' './config.yml' './defaults.yml'
##
## Resultado:
##   .image.php_version -> NW_DEV_IMAGE__PHP_VERSION
##
## Parâmetros:
##   $1 YAML value path.
##   $2 YAML configuration file path.
##   $3 YAML defaults file path.
###
load_yaml_env_value() {
    local yaml_path="${1:-}"
    local config_file="${2:-}"
    local defaults_file="${3:-}"
    local variable_name
    local value
    local yq_output

    if [[ -z "$yaml_path" || -z "$config_file" || -z "$defaults_file" ]]; then
        echo "Uso: load_yaml_env_value <caminho_yml> <arquivo_configuracao> <arquivo_defaults>" >&2
        return 2
    fi

    if [[ ! -f "$config_file" ]]; then
        echo "Arquivo de configuração não encontrado: $config_file" >&2
        return 2
    elif [[ ! -f "$defaults_file" ]]; then
        echo "Arquivo de defaults não encontrado: $defaults_file" >&2
        return 2
    fi

    variable_name="$(yaml_path_to_env_name "$yaml_path" "NW_DEV_")"

    # Preserve the value if the variable was already defined.
    if [[ -v "$variable_name" ]]; then
        return 0
    fi

    if ! yq_output="$(yq -r "$yaml_path" "$config_file" 2>&1)"; then
        echo "Erro ao ler a configuração '$yaml_path' em '$config_file'." >&2
        echo "$yq_output" >&2
        return 2
    fi

    value="$yq_output"

    if [[ -z "$value" || "$value" == "null" ]]; then
        if ! yq_output="$(yq -r "$yaml_path" "$defaults_file" 2>&1)"; then
            echo "Erro ao ler a configuração padrão '$yaml_path' em '$defaults_file'." >&2
            echo "$yq_output" >&2
            return 2
        fi

        value="$yq_output"
    fi

    if [[ -z "$value" || "$value" == "null" ]]; then
        echo "Configuração obrigatória não definida: $yaml_path" >&2
        echo "Arquivo de configuração: $config_file" >&2
        echo "Arquivo de defaults: $defaults_file" >&2
        echo "Variável esperada: $variable_name" >&2
        return 1
    fi

    export "$variable_name=$value"

    return 0
}
export -f load_yaml_env_value

###
## Load an optional value from a YAML file into an environment variable,
## using a fallback when the value does not exist.
##
## Comportamento:
## - Uses the load_yaml_env_value function.
## - If load_yaml_env_value can load the value from the configuration file
##   or the defaults file, retain the loaded value.
## - If the value exists in neither the configuration nor defaults file,
##   is empty or null, use the supplied fallback.
## - If the variable already exists, preserve its current value.
## - Usage errors, missing files, and actual YAML read errors still return errors.
## - Export the created variable so child commands can access it.
##
## Example:
##   load_yaml_env_value_or_fallback '.image.php_version' '8.2' './config.yml' './defaults.yml'
##
## Resultado:
##   .image.php_version -> NW_DEV_IMAGE__PHP_VERSION
##
## Parâmetros:
##   $1 YAML value path.
##   $2 Fallback value.
##   $3 YAML configuration file path.
##   $4 YAML defaults file path.
###
load_yaml_env_value_or_fallback() {
    local yaml_path="${1:-}"
    local fallback="${2-}"
    local config_file="${3:-}"
    local defaults_file="${4:-}"
    local variable_name
    local result_code
    local error_file

    if [[ -z "$yaml_path" || -z "$config_file" || -z "$defaults_file" ]]; then
        echo "Uso: load_yaml_env_value_or_fallback <caminho_yml> <fallback> <arquivo_configuracao> <arquivo_defaults>" >&2
        return 2
    elif [[ ! -f "$config_file" ]]; then
        echo "Arquivo de configuração não encontrado: $config_file" >&2
        return 2
    elif [[ ! -f "$defaults_file" ]]; then
        echo "Arquivo de defaults não encontrado: $defaults_file" >&2
        return 2
    fi

    variable_name="$(yaml_path_to_env_name "$yaml_path" "NW_DEV_")"

    # Preserve the value if the variable was already defined.
    if [[ -v "$variable_name" ]]; then
        return 0
    fi

    if ! error_file="$(mktemp)"; then
        echo "Não foi possível criar arquivo temporário para capturar erros." >&2
        return 2
    fi

    # Try loading normally while capturing the automatic error message.
    if load_yaml_env_value "$yaml_path" "$config_file" "$defaults_file" 2>"$error_file"; then
        rm -f "$error_file"
        return 0
    else
        result_code=$?
    fi

    # Validation and usage errors remain errors.
    if [[ $result_code -ne 1 ]]; then
        cat "$error_file" >&2
        rm -f "$error_file"
        return "$result_code"
    fi

    rm -f "$error_file"

    export "$variable_name=$fallback"

    return 0
}
export -f load_yaml_env_value_or_fallback

###
## Load all scalar values from YAML files into environment variables.
##
## Comportamento:
## - Find all scalar values in the configuration and defaults files.
## - Ignora arrays e qualquer valor dentro de arrays.
## - For each path found, call load_yaml_env_value.
## - The configuration file takes precedence over the defaults file.
## - load_yaml_env_value still generates the variable name automatically.
## - If the variable already exists, load_yaml_env_value preserves its current value.
##
## Example:
##   load_nw_dev_configs './config.yml' './defaults.yml'
##
## Com este YAML:
##   image:
##     php_version: 8.2
##   webserver:
##     server_port: 80
##
## Resultado:
##   .image.php_version      -> NW_DEV_IMAGE__PHP_VERSION
##   .webserver.server_port  -> NW_DEV_WEBSERVER_SERVER_PORT
##
## Arrays are ignored:
##   services:
##     - name: app
##
## The path ".services.0.name" will not be loaded.
##
## Parâmetros:
##   $1 YAML configuration file path.
##   $2 YAML defaults file path.
###
load_nw_dev_configs() {
    local config_file="${1:-}"
    local defaults_file="${2:-}"
    local yaml_paths
    local yaml_path

    requires_nw_project

    if [[ -z "$config_file" || -z "$defaults_file" ]]; then
        echo "Uso: load_nw_dev_configs <arquivo_configuracao> <arquivo_defaults>" >&2
        return 2
    elif [[ ! -f "$config_file" ]]; then
        echo "Arquivo de configuração não encontrado: $config_file" >&2
        return 2
    elif [[ ! -f "$defaults_file" ]]; then
        echo "Arquivo de defaults não encontrado: $defaults_file" >&2
        return 2
    fi

    # List all scalar paths from the configuration and defaults files.
    # Example output:
    # .image.php_version
    # .webserver.server_port
    if ! yaml_paths="$(
        {
            yq -r '.. | select(kind == "scalar") | path | "." + join(".")' "$config_file"
            yq -r '.. | select(kind == "scalar") | path | "." + join(".")' "$defaults_file"
        } 2>&1 | sort -u
    )"; then
        echo "Erro ao listar as configurações em '$config_file' e '$defaults_file'." >&2
        echo "$yaml_paths" >&2
        return 1
    fi

    while IFS= read -r yaml_path; do
        [[ -z "$yaml_path" ]] && continue

        # Ignore any path containing an array index.
        # Example:
        # .services.0.name
        # .items.1
        if [[ "$yaml_path" =~ (^|\.)([0-9]+)(\.|$) ]]; then
            continue
        fi

        load_yaml_env_value "$yaml_path" "$config_file" "$defaults_file" || return $?
    done <<<"$yaml_paths"

    if [[ -z "${NW_DEV_IMAGE__TAG:-}" ]]; then
        NW_DEV_IMAGE__TAG="$(generate_nw_image_tag "${NW_DEV_IMAGE__PHP_VERSION:?}" "${NW_DEV_IMAGE__NODE_VERSION:?}" "${NW_DEV_IMAGE__INCLUDE_SQLSRV:-}")"
        export NW_DEV_IMAGE__TAG
    fi

    return 0
}
export -f load_nw_dev_configs

####
### Load project settings from nw-dev.yml
####
#load_nw_dev_configs() {
#    requires_nw_project
#
#    load_yaml_env_value_or_fallback '.image.php_version' "8.2" "$_NW_DEV_CONFIG_FILE"
#    load_yaml_env_value_or_fallback '.image.node_version' "22" "$_NW_DEV_CONFIG_FILE"
#    load_yaml_env_value_or_fallback '.image.include_sqlsrv' "false" "$_NW_DEV_CONFIG_FILE"
#
#    if [[ -z "${NW_DEV_IMAGE__TAG:-}" ]]; then
#        NW_DEV_IMAGE__TAG="$(generate_nw_image_tag "$NW_DEV_IMAGE__PHP_VERSION" "$NW_DEV_IMAGE__NODE_VERSION" "$NW_DEV_IMAGE__INCLUDE_SQLSRV")"
#        export NW_DEV_IMAGE__TAG
#    fi
#}
#export -f load_nw_dev_configs
