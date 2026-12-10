#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_PHP_LOADED:-}" ]] && return 0
__WPR_LIB_PHP_LOADED=1

###
## PHP configuration resolution (php section of wp-runtime.yml).
##
## Layers, from lowest to highest priority:
##   1. configs/defaults.yml (php section)
##   2. the active profile (php.profile), one of the profiles defined in configs/php-profiles.yml
##   3. direct php.* values (override already merged)
## Empty or null values are removed from every layer before merging.
###

# shellcheck disable=SC2016,SC2089 # jq program: "$" and quotes are intentionally literal
__WPR_JQ_PHP_RESOLVE='
def typed_keys: ["memory_limit", "upload_max_filesize", "post_max_size", "max_execution_time", "max_input_time", "max_input_vars"];
def layer_keys: typed_keys + ["ini", "fpm"];
def fpm_keys: ["avg_mem_per_child_mb", "max_requests"];
def blocked_ini_keys: ["extension", "zend_extension", "auto_prepend_file", "auto_append_file", "sendmail_path", "mail.log"];

def fail($message): error("Erro: " + $message);

def clean:
    if type == "object" then
        with_entries(select(.value != "" and .value != null) | .value |= clean)
    else . end;

def size($key):
    tostring
    | if test("^[0-9]+[KMGkmg]?\\z") then ascii_upcase
      else fail("\($key): tamanho inválido (use um número com sufixo opcional K, M ou G, ex.: 256M)") end;

def integer($key; $min):
    (if type == "number" and . == floor then .
     elif type == "string" and test("^-?[0-9]+\\z") then tonumber
     else fail("\($key): deve ser um número inteiro") end)
    | if . < $min then fail("\($key): deve ser maior ou igual a \($min)") else . end;

def bytes:
    capture("^(?<n>[0-9]+)(?<u>[KMG]?)$")
    | (.n | tonumber) * ({"": 1, "K": 1024, "M": 1048576, "G": 1073741824}[.u]);

def check_object($where):
    if type != "object" then fail("\($where): deve ser um objeto") else . end;

# Unknown keys are ignored, as in the rest of the configuration.
def known_keys($allowed):
    with_entries(select(.key as $key | $allowed | index($key) != null));

def check_ini($where):
    check_object($where)
    | with_entries(
        .key as $key
        | if ($key | test("^[A-Za-z0-9_.]+\\z") | not) then
            fail("\($where): nome de diretiva inválido: \"\($key)\"")
          elif (blocked_ini_keys | index($key | ascii_downcase)) != null then
            fail("\($where).\($key): diretiva não permitida")
          elif (typed_keys | index($key)) != null then
            fail("\($where).\($key): use a chave php.\($key) em vez de ini")
          elif (.value | type) == "boolean" or (.value | type) == "number" then .
          elif (.value | type) != "string" then
            fail("\($where).\($key): o valor deve ser texto, número ou booleano")
          elif (.value | test("[\\n\\r]") or (explode | any(. == 0))) then
            fail("\($where).\($key): o valor não pode conter quebras de linha nem caracteres nulos")
          elif (.value | contains("${")) then
            fail("\($where).\($key): o valor não pode conter \"${\"")
          else . end
      );

# Validate and normalize one layer (defaults, a profile or the direct values).
def layer($where):
    check_object($where)
    | known_keys(layer_keys)
    | (if has("memory_limit") then .memory_limit |= (if tostring == "-1" then "-1" else size("\($where).memory_limit") end) else . end)
    | (if has("upload_max_filesize") then .upload_max_filesize |= size("\($where).upload_max_filesize") else . end)
    | (if has("post_max_size") then .post_max_size |= size("\($where).post_max_size") else . end)
    | (if has("max_execution_time") then .max_execution_time |= integer("\($where).max_execution_time"; 0) else . end)
    | (if has("max_input_time") then .max_input_time |= integer("\($where).max_input_time"; -1) else . end)
    | (if has("max_input_vars") then .max_input_vars |= integer("\($where).max_input_vars"; 1) else . end)
    | (if has("ini") then .ini |= check_ini("\($where).ini") else . end)
    | (if has("fpm") then
        .fpm |= (
            check_object("\($where).fpm")
            | known_keys(fpm_keys)
            | (if has("avg_mem_per_child_mb") then .avg_mem_per_child_mb |= integer("\($where).fpm.avg_mem_per_child_mb"; 1) else . end)
            | (if has("max_requests") then .max_requests |= integer("\($where).fpm.max_requests"; 1) else . end)
        )
      else . end);

def origins($defaults; $profile; $direct; $profile_label):
    def origin($path):
        if ($direct | getpath($path)) != null then "direto"
        elif ($profile | getpath($path)) != null then $profile_label
        elif ($defaults | getpath($path)) != null then "default"
        else null end;
    ([typed_keys[] | [.]]
        + ([$defaults.fpm, $profile.fpm, $direct.fpm] | map(. // {} | keys[]) | unique | map(["fpm", .]))
        + ([$defaults.ini, $profile.ini, $direct.ini] | map(. // {} | keys[]) | unique | map(["ini", .])))
    | map({key: join("."), value: origin(.)})
    | map(select(.value != null))
    | from_entries;

(($php // {}) | clean | check_object("php")) as $section
| (($defaults // {}) | clean | check_object("defaults.php")) as $defaults_section
| ($defaults_section | del(.profile) | layer("defaults.php")) as $defaults
| (($profiles_config // {}) | clean | check_object("php-profiles.yml")
    | with_entries(.key as $name | .value |= layer("php-profiles.yml: \($name)"))) as $profiles
# Active profile: php.profile from the project (override merged), otherwise from the defaults
| (($section.profile // $defaults_section.profile // "") | tostring) as $active
| (if $active == "" then {}
   elif ($profiles | has($active) | not) then
        fail("php.profile: perfil inexistente: \"\($active)\". Perfis disponíveis: \($profiles | keys | join(", "))")
   else $profiles[$active] end) as $profile
| ($section | del(.profile) | layer("php")) as $direct
| ($defaults * $profile * $direct) as $merged
# Every limit must be defined by some layer (defaults, active profile or direct values)
| ((typed_keys - ["post_max_size"] | map(select($merged[.] == null)))
    + (fpm_keys | map(select(($merged.fpm // {})[.] == null) | "fpm." + .))) as $missing
| if ($missing | length) > 0 then
    fail("\($missing | map("php." + .) | join(", ")) não definido(s): defina php.profile ou as chaves diretamente na seção php")
  else . end
# post_max_size set directly is kept as is (and validated below); otherwise it grows with upload_max_filesize
| (if $direct.post_max_size != null then {derived: false, post: $direct.post_max_size}
   else ([($merged.post_max_size // "96M"), $merged.upload_max_filesize] | max_by(bytes)) as $value
        | {derived: ($value != $merged.post_max_size), post: $value}
   end) as $post
| ($merged | .post_max_size = $post.post) as $effective
| if ($effective.post_max_size | bytes) < ($effective.upload_max_filesize | bytes) then
    fail("php.post_max_size (\($effective.post_max_size)) deve ser maior ou igual a php.upload_max_filesize (\($effective.upload_max_filesize))")
  else . end
| {
    effective: ($effective + {
        ini: ($effective.ini // {}),
        fpm: ($effective.fpm // {}),
        active_profile: (if $active == "" then null else $active end)
    }),
    origins: (origins($defaults; $profile; $direct; "perfil:\($active)")
        + (if $post.derived then {post_max_size: "derivado"} else {} end)),
    profiles: ($profiles | keys),
    warnings: [
        (if $effective.memory_limit == "-1" then
            "php.memory_limit = -1: o cálculo de pm.max_children passa a depender apenas de php.fpm.avg_mem_per_child_mb"
         elif ($effective.memory_limit | bytes) < ($effective.post_max_size | bytes) then
            "php.memory_limit (\($effective.memory_limit)) é menor que php.post_max_size (\($effective.post_max_size))"
         else empty end),
        (if $effective.max_execution_time > 3600 then
            "php.max_execution_time (\($effective.max_execution_time)s) é maior que 3600 segundos"
         else empty end)
    ]
  }
'
# shellcheck disable=SC2090
export __WPR_JQ_PHP_RESOLVE

###
## Resolve the effective PHP configuration.
##
## Prints {effective, origins, profiles} as JSON, warnings go to stderr.
###
resolve_wpr_php_json() {
    local config_file="${1:-}"
    local override_file="${2:-}"
    local defaults_file="${3:-}"
    local php_json
    local defaults_php_json
    local profiles_json
    local resolved_json
    local error_file
    local status=0
    local warning

    if [[ -z "$config_file" || -z "$defaults_file" ]]; then
        echo "Uso: resolve_wpr_php_json <config_file> [override_file] <defaults_file>" >&2
        return 2
    fi

    php_json="$(build_wpr_effective_config_json "$config_file" "$override_file" | jq -c '.php // {}')" || return 1
    defaults_php_json="$(yq -o=json '.php // {}' "$defaults_file")" || return 1
    profiles_json="$(yq -o=json '. // {}' "${_WPR_PHP_PROFILES_FILE:?}")" || return 1

    error_file="$(mktemp)"
    resolved_json="$(jq -cn \
        --argjson php "$php_json" \
        --argjson defaults "$defaults_php_json" \
        --argjson profiles_config "$profiles_json" \
        "$__WPR_JQ_PHP_RESOLVE" 2>"$error_file")" || status=$?

    if [[ "$status" -ne 0 ]]; then
        sed -E 's/^jq: error \(at [^)]*\): //' "$error_file" >&2
        rm -f "$error_file"
        return 1
    fi
    rm -f "$error_file"

    while IFS= read -r warning; do
        [[ -n "$warning" ]] && echo "Aviso: $warning" >&2
    done < <(jq -r '.warnings[]' <<<"$resolved_json")

    jq -c 'del(.warnings)' <<<"$resolved_json"
}
export -f resolve_wpr_php_json

###
## Write the PHP ini file mounted at /usr/local/etc/php/conf.d/zz-wp-runtime.ini (read by PHP-FPM and the PHP CLI).
##
## Values were already validated by resolve_wpr_php_json. The file is rendered by jq from the manifest, never by
## shell interpolation. Strings are quoted (escaping " and \); numbers, sizes, booleans and constant expressions such
## as E_ALL & ~E_DEPRECATED stay unquoted so PHP evaluates them. The existing file is rewritten in place to keep its
## inode, so a bind mount in a running container sees the new content.
###
write_wpr_php_ini() {
    local manifest_path="${1:-}"
    local output_file="${2:-}"
    local tmp_file

    if [[ -z "$manifest_path" || ! -f "$manifest_path" || -z "$output_file" ]]; then
        echo "Uso: write_wpr_php_ini <manifesto> <arquivo_saida>" >&2
        return 2
    fi

    mkdir -p "$(dirname -- "$output_file")"
    tmp_file="$(mktemp)"

    if ! jq -r '
        def render:
            if type == "boolean" then (if . then "On" else "Off" end)
            elif type == "number" then tostring
            elif test("^-?[0-9]+(\\.[0-9]+)?\\z") or test("^[0-9]+[KMGkmg]\\z") then .
            elif test("^~?[A-Z_][A-Z0-9_]*( *[&|^] *~?[A-Z_][A-Z0-9_]*)*\\z") then .
            else "\"" + (gsub("\\\\"; "\\\\") | gsub("\""; "\\\"")) + "\""
            end;

        .php_effective as $php
        | "; Generated by wp-runtime. Do not edit: configure the php section of wp-runtime.yml instead.",
          "",
          (["memory_limit", "upload_max_filesize", "post_max_size", "max_execution_time", "max_input_time", "max_input_vars"][]
            | "\(.) = \($php[.] | render)"),
          (if ($php.ini | length) > 0 then
              "", ($php.ini | to_entries[] | "\(.key) = \(.value | render)")
           else empty end)
    ' "$manifest_path" >"$tmp_file"; then
        rm -f "$tmp_file"
        echo "Erro: falha ao gerar $output_file" >&2
        return 1
    fi

    cat "$tmp_file" >"$output_file"
    rm -f "$tmp_file"
}
export -f write_wpr_php_ini
