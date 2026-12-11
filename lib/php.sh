#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_PHP_LOADED:-}" ]] && return 0
__WPR_LIB_PHP_LOADED=1

###
## PHP configuration resolution (php section).
##
## Layers, from lowest to highest priority, merged recursively:
##   1. configs/defaults.yml
##   2. wp-runtime.yml|yaml (project)
##   3. wp-runtime.override.yml|yaml (local override)
## Empty or null values are dropped from every layer, so they fall back to the lower layers.
##
## Structure:
##   php.ini.<directive>   PHP directives written to zz-wp-runtime.ini (open list, validated)
##   php.fpm.<option>      PHP-FPM options and wp-runtime parameters (closed list)
##   php.fpm.pm.<option>   pm.* directives of the PHP-FPM pool (closed list)
###

# PHP ini constant expressions, such as E_ALL & ~(E_DEPRECATED | E_STRICT): constants or integers joined by &, | and
# ^, with ~ and ! and parentheses. Only expressions with an operator or parenthesis and single E_* constants are
# written unquoted, so PHP evaluates them; every other string is quoted, since PHP reads bare words such as NONE, OFF,
# NO, NULL, ON, TRUE or YES as booleans.
# shellcheck disable=SC2016,SC2089 # jq program: "$" and quotes are intentionally literal
__WPR_JQ_PHP_INI_EXPRESSION='
# Written only with the characters of a constant expression and at least one operator or parenthesis
def ini_expression_like:
    type == "string" and test("^[A-Z0-9_ ()&|^~!]+\\z") and test("[()&|^~!]");

def ini_constant_expression:
    type == "string"
    and test("^[A-Z0-9_ ()&|^~!]+\\z")
    and ([scan("[A-Z_][A-Z0-9_]*|[0-9]+|[()&|^~!]")]
        | reduce .[] as $token ({depth: 0, operand: true, ok: true};
            if $token == "(" then
                .ok = (.ok and .operand) | .depth += 1
            elif $token == ")" then
                .ok = (.ok and (.operand | not) and .depth > 0) | .depth -= 1 | .operand = false
            elif ($token == "~" or $token == "!") then
                .ok = (.ok and .operand)
            elif ($token == "&" or $token == "|" or $token == "^") then
                .ok = (.ok and (.operand | not)) | .operand = true
            else
                .ok = (.ok and .operand) | .operand = false
            end)
        | .ok and .depth == 0 and (.operand | not));

def ini_unquoted_expression:
    ini_constant_expression and (test("[()&|^~!]") or test("^ *E_[A-Z0-9_]+ *\\z"));
'
# shellcheck disable=SC2090
export __WPR_JQ_PHP_INI_EXPRESSION

# shellcheck disable=SC2016,SC2089 # jq program: "$" and quotes are intentionally literal
__WPR_JQ_PHP_RESOLVE='
def mib: 1048576;

# Values every resolution needs; configs/defaults.yml defines all of them
def required_paths: [
    ["ini", "memory_limit"], ["ini", "upload_max_filesize"], ["ini", "post_max_size"],
    ["ini", "max_execution_time"], ["ini", "max_input_time"], ["ini", "max_input_vars"],
    ["fpm", "avg_mem_per_child_mb"], ["fpm", "pm", "max_requests"]
];

# INI directives that load or execute code, or run arbitrary binaries (compared case-insensitively)
def blocked_ini_keys: [
    "extension", "zend_extension", "extension_dir",
    "auto_prepend_file", "auto_append_file",
    "opcache.preload", "opcache.preload_user",
    "ffi.preload",
    "sendmail_path", "mail.log"
];

# Supported options
def fpm_keys: ["avg_mem_per_child_mb", "request_terminate_timeout", "pm"];
def pm_keys: ["max_requests"];

# Pool options written by wp-runtime-generate-fpm-conf.sh
def reserved_fpm_keys: [
    "listen", "user", "group", "clear_env", "env",
    "catch_workers_output", "decorate_workers_output", "access.log", "slowlog"
];
# Calculated from avg_mem_per_child_mb and the container CPU and memory limits
def reserved_pm_keys: ["max_children", "start_servers", "min_spare_servers", "max_spare_servers"];

def is_in($list): . as $value | any($list[]; . == $value);

def clean:
    if type == "object" then
        with_entries(select(.value != "" and .value != null) | .value |= clean)
    else . end;

def object_at($where):
    if type != "object" then error("\($where): must be an object") else . end;

def size($where):
    tostring
    | if test("^[0-9]+[KMGkmg]?\\z") then ascii_upcase
      else error("\($where): invalid size (use a number with an optional K, M or G suffix, e.g. 256M)") end;

def integer($where; $min):
    (if type == "number" and . == floor then .
     elif type == "string" and test("^-?[0-9]+\\z") then tonumber
     else error("\($where): must be an integer") end)
    | if . < $min then error("\($where): must be greater than or equal to \($min)") else . end;

def bytes:
    capture("^(?<n>[0-9]+)(?<u>[KMG]?)$")
    | (.n | tonumber) * ({"": 1, "K": 1024, "M": mib, "G": 1073741824}[.u]);

# Validation of a single php.ini value
def ini_value($where; $key):
    if $key == "memory_limit" then (if tostring == "-1" then "-1" else size($where) end)
    elif $key == "upload_max_filesize" or $key == "post_max_size" then size($where)
    elif $key == "max_execution_time" then integer($where; 0)
    elif $key == "max_input_time" then integer($where; -1)
    elif $key == "max_input_vars" then integer($where; 1)
    elif type == "boolean" or type == "number" then .
    elif type != "string" then
        error("\($where): the value must be a string, number or boolean"
            + " (use the full directive name as the key, e.g. opcache.revalidate_freq)")
    elif test("[\\n\\r]") or (explode | any(. == 0)) then
        error("\($where): the value cannot contain line breaks or null characters")
    elif contains("${") then
        error("\($where): the value cannot contain \"${\"")
    elif ini_expression_like and (ini_constant_expression | not) then
        error("\($where): invalid constant expression (check operators and parentheses)")
    else . end;

def check_ini:
    object_at("php.ini")
    | with_entries(
        .key as $key
        | "php.ini.\($key)" as $where
        | if ($key | test("^[A-Za-z0-9_.]+\\z") | not) then
            error("php.ini: invalid directive name: \"\($key)\"")
          elif ($key | ascii_downcase | is_in(blocked_ini_keys)) then
            error("\($where): directive not allowed (it loads or runs code)")
          else .value |= ini_value($where; $key) end
      );

def check_pm:
    if type != "object" then
        error("php.fpm.pm: must be an object of pm.* directives"
            + " (the process manager mode, pm = dynamic, is set by wp-runtime)")
    else
        with_entries(
            .key as $key
            | "php.fpm.pm.\($key)" as $where
            | if $key == "max_requests" then .value |= integer($where; 0)
              elif ($key | is_in(reserved_pm_keys)) then
                error("\($where): reserved option, calculated by wp-runtime from php.fpm.avg_mem_per_child_mb"
                    + " and the container CPU and memory limits")
              else
                error("\($where): unsupported option (supported: \(pm_keys | join(", ")))")
              end
        )
    end;

def check_fpm:
    object_at("php.fpm")
    | with_entries(
        .key as $key
        | "php.fpm.\($key)" as $where
        | if $key == "avg_mem_per_child_mb" then .value |= integer($where; 1)
          elif $key == "request_terminate_timeout" then .value |= integer($where; 0)
          elif $key == "pm" then .value |= check_pm
          elif ($key | startswith("pm.")) then
            error("\($where): use php.fpm.pm.\($key | ltrimstr("pm.")) instead")
          elif ($key | test("^php_(admin_)?(value|flag)")) then
            error("\($where): set PHP directives in php.ini instead")
          elif ($key | is_in(reserved_fpm_keys)) or ($key | startswith("listen.")) then
            error("\($where): reserved option, set by wp-runtime")
          else
            error("\($where): unsupported option (supported: \(fpm_keys | join(", ")))")
          end
      );

def check_section:
    object_at("php")
    | with_entries(
        .key as $key
        | if $key == "ini" then .value |= check_ini
          elif $key == "fpm" then .value |= check_fpm
          elif $key == "profile" then
            error("php.profile: profiles are not supported; set the values in php.ini and php.fpm"
                + " (use wp-runtime.override.yml to try other values locally)")
          else
            error("php.\($key): unsupported option; use php.ini.\($key) for PHP directives or php.fpm for PHP-FPM")
          end
      );

# Validate one layer; errors name the file that defines the value
def layer($label):
    try (. // {} | clean | check_section)
    catch error("Error in \($label): \(.)");

# Room for multipart boundaries, part headers and the other form fields of an upload: 25% of the file limit, at
# least 1M
def multipart_margin: [mib, . / 4] | max;

($defaults | layer($defaults_label)) as $d
| ($project | layer($project_label)) as $p
| ($override | layer($override_label)) as $o
| ($d * $p * $o) as $merged

| (required_paths | map(select(. as $path | $merged | getpath($path) == null) | "php." + join("."))) as $missing
| if ($missing | length) > 0 then
    error("Error: \($missing | join(", ")) not defined in \($defaults_label)")
  else . end

| def origin($path):
    if ($o | getpath($path)) != null then $override_label
    elif ($p | getpath($path)) != null then $project_label
    else $defaults_label end;

  $merged.ini as $ini
| ($ini.upload_max_filesize | bytes) as $upload
| ($upload + ($upload | multipart_margin)) as $upload_body

# A post_max_size coming from the defaults grows with upload_max_filesize, keeping the multipart margin. A value set
# by the project or the override is kept and only validated.
| (origin(["ini", "post_max_size"]) == $defaults_label
    and $ini.post_max_size != "0"
    and ($ini.post_max_size | bytes) < $upload_body) as $post_derived
| (if $post_derived then "\(($upload_body / mib) | ceil)M" else $ini.post_max_size end) as $post
| if $post != "0" and ($post | bytes) < $upload then
    error("Error: php.ini.post_max_size (\($post)) must be greater than or equal to"
        + " php.ini.upload_max_filesize (\($ini.upload_max_filesize))")
  else . end

# request_terminate_timeout: explicit value, or max_execution_time + 5 (0, disabled, when PHP has no limit)
| $ini.max_execution_time as $execution_time
| $merged.fpm.request_terminate_timeout as $explicit_timeout
| (if $explicit_timeout != null then $explicit_timeout
   elif $execution_time == 0 then 0
   else $execution_time + 5 end) as $timeout

| {
    effective: {
        ini: ($ini | .post_max_size = $post),
        fpm: ($merged.fpm | .request_terminate_timeout = $timeout)
    },
    origins: (
        ([$merged | paths(type != "object")] | map({key: join("."), value: origin(.)}) | from_entries)
        + (if $post_derived then {"ini.post_max_size": "auto"} else {} end)
        + (if $explicit_timeout == null then {"fpm.request_terminate_timeout": "auto"} else {} end)
    ),
    nginx: {
        # 0 disables the request body limit in both PHP and Nginx
        client_max_body_size: $post,
        # Beyond the PHP-FPM timeout, so PHP-FPM ends slow requests before Nginx gives up on them
        fastcgi_read_timeout: (if $timeout > 0 then "\($timeout + 5)s" else "3600s" end)
    },
    warnings: [
        (if $post != "0" and ($post | bytes) < $upload + mib then
            "php.ini.post_max_size (\($post)) leaves less than 1M above php.ini.upload_max_filesize"
                + " (\($ini.upload_max_filesize)): uploads close to the limit may be rejected"
         else empty end),
        (if $explicit_timeout != null and $explicit_timeout > 0
            and ($execution_time == 0 or $explicit_timeout <= $execution_time) then
            "php.fpm.request_terminate_timeout (\($explicit_timeout)s) is not greater than"
                + " php.ini.max_execution_time (\($execution_time)s): PHP-FPM may end requests before the PHP limit"
         else empty end)
    ]
  }
'
# shellcheck disable=SC2090
export __WPR_JQ_PHP_RESOLVE

###
## Resolve the effective PHP configuration.
##
## Prints {effective, origins, nginx} as JSON; warnings go to stderr. Without a project file only the defaults are
## resolved.
###
resolve_wpr_php_json() {
    local config_file="${1:-}"
    local override_file="${2:-}"
    local defaults_file="${3:-}"
    local defaults_json
    local project_json='{}'
    local override_json='{}'
    local resolved_json
    local error_file
    local status=0
    local warning

    if [[ -z "$defaults_file" ]]; then
        echo "Usage: resolve_wpr_php_json [config_file] [override_file] <defaults_file>" >&2
        return 2
    fi

    defaults_json="$(yq -o=json '.php // {}' "$defaults_file")" || return 1
    if [[ -n "$config_file" && -f "$config_file" ]]; then
        project_json="$(yq -o=json '.php // {}' "$config_file")" || return 1
    fi
    if [[ -n "$override_file" && -f "$override_file" ]]; then
        override_json="$(yq -o=json '.php // {}' "$override_file")" || return 1
    fi

    error_file="$(mktemp)"
    resolved_json="$(jq -cn \
        --argjson defaults "$defaults_json" \
        --argjson project "$project_json" \
        --argjson override "$override_json" \
        --arg defaults_label "$(basename -- "$defaults_file")" \
        --arg project_label "$(basename -- "${config_file:-wp-runtime.yml}")" \
        --arg override_label "$(basename -- "${override_file:-wp-runtime.override.yml}")" \
        "$__WPR_JQ_PHP_INI_EXPRESSION $__WPR_JQ_PHP_RESOLVE" 2>"$error_file")" || status=$?

    if [[ "$status" -ne 0 ]]; then
        sed -E 's/^jq: error \(at [^)]*\): //' "$error_file" >&2
        rm -f "$error_file"
        return 1
    fi
    rm -f "$error_file"

    while IFS= read -r warning; do
        [[ -n "$warning" ]] && echo "Warning: $warning" >&2
    done < <(jq -r '.warnings[]' <<<"$resolved_json")

    jq -c 'del(.warnings)' <<<"$resolved_json"
}
export -f resolve_wpr_php_json

###
## Write the PHP ini file mounted at /usr/local/etc/php/conf.d/zz-wp-runtime.ini (read by PHP-FPM and the PHP CLI).
##
## Values were already validated by resolve_wpr_php_json. The file is rendered by jq from the manifest, never by
## shell interpolation. Strings are quoted (escaping " and \); numbers, sizes, booleans and constant expressions such
## as E_ALL & ~(E_DEPRECATED | E_STRICT) stay unquoted so PHP evaluates them.
###
write_wpr_php_ini() {
    local manifest_path="${1:-}"
    local output_file="${2:-}"
    local tmp_file

    if [[ -z "$manifest_path" || ! -f "$manifest_path" || -z "$output_file" ]]; then
        echo "Usage: write_wpr_php_ini <manifest> <output_file>" >&2
        return 2
    fi

    mkdir -p "$(dirname -- "$output_file")"
    tmp_file="$(mktemp)"

    if ! jq -r "$__WPR_JQ_PHP_INI_EXPRESSION"'
        def render:
            if type == "boolean" then (if . then "On" else "Off" end)
            elif type == "number" then tostring
            elif test("^-?[0-9]+(\\.[0-9]+)?\\z") or test("^[0-9]+[KMGkmg]\\z") then .
            elif ini_unquoted_expression then .
            else "\"" + (gsub("\\\\"; "\\\\") | gsub("\""; "\\\"")) + "\""
            end;

        "; Generated by wp-runtime. Do not edit: configure php.ini in wp-runtime.yml instead.",
        "",
        (.php_effective.ini | to_entries[] | "\(.key) = \(.value | render)")
    ' "$manifest_path" >"$tmp_file"; then
        rm -f "$tmp_file"
        echo "Error: failed to write $output_file" >&2
        return 1
    fi

    cat "$tmp_file" >"$output_file"
    rm -f "$tmp_file"
}
export -f write_wpr_php_ini

###
## Write the PHP ini of the manifest to <php_dir>/zz-wp-runtime.<checksum>.ini and print its path.
##
## Each content gets its own file, which is never rewritten: running containers keep the ini they were created with
## until they are recreated, even when a new configuration is being applied or failed to apply.
###
write_wpr_php_ini_file() {
    local manifest_path="${1:-}"
    local php_dir="${2:-}"
    local tmp_file
    local checksum
    local ini_file

    if [[ -z "$manifest_path" || ! -f "$manifest_path" || -z "$php_dir" ]]; then
        echo "Usage: write_wpr_php_ini_file <manifest> <php_dir>" >&2
        return 2
    fi

    mkdir -p "$php_dir"
    tmp_file="$(mktemp "$php_dir/.zz-wp-runtime.XXXXXX")"
    if ! write_wpr_php_ini "$manifest_path" "$tmp_file" || ! checksum="$(cksum <"$tmp_file" | cut -d ' ' -f 1)"; then
        rm -f "$tmp_file"
        return 1
    fi

    ini_file="$php_dir/zz-wp-runtime.$checksum.ini"
    if [[ -f "$ini_file" ]]; then
        rm -f "$tmp_file"
    else
        chmod 0644 "$tmp_file"
        mv -f "$tmp_file" "$ini_file"
    fi

    printf '%s\n' "$ini_file"
}
export -f write_wpr_php_ini_file

# Format version of the PHP state files (applied.json). A state with another version is treated as missing.
export __WPR_PHP_STATE_VERSION=1

###
## Write a PHP state: the ini file mounted in the wordpress container and the PHP-FPM and Nginx values passed to the
## containers with it.
##
## <php_dir>/applied.json holds the state of the existing containers. Commands that do not apply the PHP configuration
## use it, so every container gets an ini and environment that match.
###
write_wpr_php_state() {
    local manifest_path="${1:-}"
    local ini_file="${2:-}"
    local output_file="${3:-}"

    if [[ -z "$manifest_path" || ! -f "$manifest_path" || ! -f "$ini_file" || -z "$output_file" ]]; then
        echo "Usage: write_wpr_php_state <manifest> <ini_file> <output_file>" >&2
        return 2
    fi

    jq \
        --argjson version "$__WPR_PHP_STATE_VERSION" \
        --arg ini_file "$(basename -- "$ini_file")" '{
            version: $version,
            ini_file: $ini_file,
            fpm: .php_effective.fpm,
            nginx: .nginx
        }' "$manifest_path" >"$output_file"
}
export -f write_wpr_php_state

###
## Tell whether <state_file> is a PHP state in the format written by this version of wp-runtime.
###
is_wpr_php_state_current() {
    local state_file="${1:-}"

    [[ -f "$state_file" ]] \
        && jq -e --argjson version "$__WPR_PHP_STATE_VERSION" '.version == $version' "$state_file" >/dev/null 2>&1
}
export -f is_wpr_php_state_current

###
## Print whether the PHP configuration of the manifest is applied to the containers:
##   applied       the applied state has the same ini and PHP-FPM and Nginx values
##   pending       the applied state differs: the changes apply on the next wpr up
##   not_applied   there is no applied state yet
###
wpr_php_state_status() {
    local manifest_path="${1:-}"
    local php_dir="${2:-}"
    local state_file="$php_dir/applied.json"
    local applied_ini_file
    local current_ini_file
    local status="pending"

    if [[ -z "$manifest_path" || ! -f "$manifest_path" || -z "$php_dir" ]]; then
        echo "Usage: wpr_php_state_status <manifest> <php_dir>" >&2
        return 2
    fi

    if ! is_wpr_php_state_current "$state_file"; then
        echo "not_applied"
        return 0
    fi

    applied_ini_file="$php_dir/$(jq -r '.ini_file' "$state_file")"
    current_ini_file="$(mktemp)"
    if write_wpr_php_ini "$manifest_path" "$current_ini_file" \
        && cmp -s "$current_ini_file" "$applied_ini_file" \
        && jq -e --slurpfile manifest "$manifest_path" \
            '(.partial // false | not) and .fpm == $manifest[0].php_effective.fpm and .nginx == $manifest[0].nginx' "$state_file" >/dev/null; then
        status="applied"
    fi
    rm -f "$current_ini_file"

    echo "$status"
}
export -f wpr_php_state_status

###
## Remove generated INIs only after inspecting the project containers, including stopped and one-off containers.
## A directory bind mount can expose all INIs under it, so keep any file beneath a mounted source as well.
###
prune_wpr_php_ini_files() {
    local php_dir="${1:-}"
    local project_name="${2:-}"
    shift 2 || return 0
    local ids id mounts source file resolved keep
    local -a mounted_sources=()

    [[ -n "$php_dir" && -d "$php_dir" && -n "$project_name" ]] || return 0
    ids="$(docker ps -aq --filter "label=com.docker.compose.project=$project_name")" || return 0
    for id in $ids; do
        mounts="$(docker inspect "$id")" || return 0
        jq -e 'type == "array" and length == 1 and (.[0].Mounts | type == "array")
            and all(.[0].Mounts[]; (.Type | type == "string") and (.Source | type == "string"))' \
            >/dev/null <<<"$mounts" || return 0
        while IFS= read -r -d '' source; do
            [[ -n "$source" ]] || continue
            resolved="$(realpath -m -- "$source")" || return 0
            mounted_sources+=("$resolved")
        done < <(jq -j '.[0].Mounts[] | .Source, "\u0000"' <<<"$mounts")
    done

    # Temporary files may belong to a concurrent writer and are left alone.
    for file in "$php_dir"/zz-wp-runtime.ini "$php_dir"/zz-wp-runtime.*.ini; do
        [[ -f "$file" ]] || continue
        for keep in "$@"; do
            [[ "$(basename -- "$file")" == "$(basename -- "$keep")" ]] && continue 2
        done
        resolved="$(realpath -m -- "$file")" || return 0
        for source in "${mounted_sources[@]}"; do
            [[ "$resolved" == "$source" || "$resolved" == "${source%/}/"* ]] && continue 2
        done
        rm -f -- "$file"
    done
}
export -f prune_wpr_php_ini_files

###
## Tell whether the docker compose arguments apply the PHP configuration: up, create and watch, which recreate
## containers whose configuration changed (unless --no-recreate or --dry-run is given).
##
## The ini is mounted and the PHP-FPM and Nginx limits are container environment variables, applied only when a
## container is created. Other commands (run, scale, start, restart, exec, ps, stop, down, config, ...) keep the
## applied configuration, so every container gets an ini and environment that match.
###
wpr_compose_applies_php_config() {
    local command=""

    while (($# > 0)); do
        if [[ -z "$command" ]]; then
            case "$1" in
                # Global options followed by a value
                -f | --file | -p | --project-name | --project-directory | --profile | --env-file | --ansi | \
                    --progress | --parallel)
                    shift
                    (($# > 0)) && shift
                    continue
                    ;;
                --dry-run)
                    return 1
                    ;;
                -*) ;;
                up | create | watch)
                    command="$1"
                    ;;
                *)
                    return 1
                    ;;
            esac
        elif [[ "$1" == "--no-recreate" || "$1" == "--dry-run" || ("$command" == "watch" && "$1" == "--no-up") ]]; then
            return 1
        fi
        shift
    done

    [[ -n "$command" ]]
}
export -f wpr_compose_applies_php_config

###
## Build an up --no-start command with the same service selection and creation options.
## create has no --no-deps option, so up is needed to preserve that selection.
###
wpr_compose_create_args() {
    local command="" arg
    while (($# > 0)); do
        arg="$1"
        if [[ -z "$command" ]]; then
            case "$arg" in
                -f | --file | -p | --project-name | --project-directory | --profile | --env-file | --ansi | \
                    --progress | --parallel)
                    printf '%s\n' "$arg"
                    shift
                    (($# > 0)) && printf '%s\n' "$1" && shift
                    continue
                    ;;
                -*) printf '%s\n' "$arg" ;;
                *)
                    command="$arg"
                    printf 'up\n--no-start\n'
                    ;;
            esac
        else
            case "$arg" in
                --build | --force-recreate | --remove-orphans | --no-build | --no-deps | --always-recreate-deps | \
                    --quiet-pull | --quiet-build | --renew-anon-volumes | -V | --yes | -y | --pull=* | --scale=*)
                    printf '%s\n' "$arg"
                    ;;
                --pull | --scale)
                    printf '%s\n' "$arg"
                    shift
                    (($# > 0)) && printf '%s\n' "$1" && shift
                    continue
                    ;;
                --attach | --no-attach | --exit-code-from | --timeout | -t | --wait-timeout)
                    shift
                    (($# > 0)) && shift
                    continue
                    ;;
                --)
                    shift
                    printf '%s\n' "$@"
                    break
                    ;;
                -*) ;;
                *) printf '%s\n' "$arg" ;;
            esac
        fi
        shift
    done
}
export -f wpr_compose_create_args
