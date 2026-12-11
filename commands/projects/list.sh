#!/usr/bin/env bash
set -Eeuo pipefail

# List resolved projects and services in the current environment

requires_wpr_project

# The listing must work with an invalid PHP configuration, which is the case where it is most needed: projects and
# services are listed and the PHP error is shown in place of the PHP values (php_config_error in the JSON output).
export _WPR_IGNORE_INVALID_PHP_CONFIG=1
export _WPR_PHP_ERRORS_IN_MODEL=1

model_file="$(mktemp)"
trap 'rm -f "$model_file"' EXIT
build_wpr_model_file "$model_file"

output_format="${usage_format:-table}"

if jq -e '.php_config_error != null' "$model_file" >/dev/null; then
    php_status="invalid"
else
    php_status="$(wpr_php_state_status "$model_file" "$(jq -r '.paths.php_dir' "$model_file")")"
fi

# Unless --show-secrets is given, values whose keys name a secret are masked (db_password, root_password, *_token,
# *_secret, api_key, ...), in the table and in the JSON output. PHP directives are matched by their last name segment,
# which also covers extension credentials such as blackfire.server_token, datadog.api_key, newrelic.license and
# mysqli.default_pw, while xdebug.idekey stays visible.
show_secrets=false
if is_true "${usage_show_secrets:-}"; then
    show_secrets=true
fi

output_model_json="$(jq -c --argjson show_secrets "$show_secrets" '
    def secret_key: test("(^|[_.-])(pass(word|wd)?|secret|token|(api|auth|private|secret)[_-]?key)$"; "i");
    def php_secret_key: test("(^|[_.-])(pass(word|wd)?|pw|secret|token|key|license(_?key)?)$"; "i");
    def mask_secrets:
        walk(
            if type == "object" then
                with_entries(
                    if (.key | secret_key) and (.value | type | IN("string", "number")) then
                        .value = "********"
                    else . end
                )
            else . end
        );
    if $show_secrets then . else with_entries(
        if .key == "php_origins" then .
        elif .key == "php_effective" then
            .value.ini |= with_entries(if .key | php_secret_key then .value = "********" else . end)
        else .value |= mask_secrets end
    ) end
' "$model_file")"

if [[ "$output_format" == "json" ]]; then
    jq --arg php_status "$php_status" '. + {php_status: $php_status}' <<<"$output_model_json"
    exit 0
elif [[ "$output_format" != "table" ]]; then
    echo "Formato inválido: $output_format" >&2
    echo "Formatos suportados: table, json" >&2
    exit 2
fi

jq -r '
    def services_label:
        if (.services | length) == 0 then
            "-"
        else
            (.services | map(.name + ":" + .command) | join(", "))
        end;

    (
        ["ROLE", "NAME", "TYPE", "HOST PATH", "CONTAINER PATH", "CONFIG", "OVERRIDE", "DEV SOURCE", "SERVICES"],
        (
            [ .active_project ] + .mapped_projects
            | map([
                .role,
                .name,
                .kind,
                .host_path,
                .container_path,
                (if .has_wp_runtime_yml then "yes" else "no" end),
                (if .has_wp_runtime_override_yml then "yes" else "no" end),
                .dev_source,
                services_label
            ])[]
        )
    )
    | @tsv
' <<<"$output_model_json" | column -t -s $'\t'

echo
if jq -e '.php_config_error != null' "$model_file" >/dev/null; then
    echo "PHP: invalid configuration, fix it and run wpr up to apply PHP changes:"
    jq -r '.php_config_error' "$model_file"
    exit 0
fi

jq -r '
    .php_origins as $origins
    | def value_label: if type == "string" then . else tojson end;
    (
        ["PHP", "VALUE", "SOURCE"],
        (.php_effective | paths(type != "object") as $path
            | ($path | join(".")) as $key
            | [$key, (getpath($path) | value_label), ($origins[$key] // "-")]),
        ["nginx.client_max_body_size", .nginx.client_max_body_size, "= ini.post_max_size"],
        ["nginx.fastcgi_read_timeout", .nginx.fastcgi_read_timeout, "= fpm.request_terminate_timeout + 5s (3600s if 0)"]
    )
    | @tsv
' <<<"$output_model_json" | column -t -s $'\t'

echo
case "$php_status" in
    applied) echo "PHP: matches the last applied configuration." ;;
    pending) echo "PHP: changes not applied yet; run wpr up to apply them." ;;
    *) echo "PHP: not applied yet; run wpr up to apply it." ;;
esac
