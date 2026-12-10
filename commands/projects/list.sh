#!/usr/bin/env bash
set -Eeuo pipefail

# List resolved projects and services in the current environment

requires_wpr_project

model_file="$(mktemp)"
trap 'rm -f "$model_file"' EXIT
build_wpr_model_file "$model_file"

output_format="${usage_format:-table}"

# Hide values whose keys look like secrets (passwords, tokens, keys)
masked_model_json="$(jq -c '
    def masked: "********";
    def mask_secrets:
        walk(
            if type == "object" then
                with_entries(
                    if (.key | test("pass|secret|token|key"; "i")) and (.value | type) != "object" and (.value | type) != "array" and (.value | type) != "boolean" then
                        .value = masked
                    else . end
                )
            else . end
        );
    mask_secrets
' "$model_file")"

if [[ "$output_format" == "json" ]]; then
    jq '.' <<<"$masked_model_json"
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
' <<<"$masked_model_json" | column -t -s $'\t'

echo
jq -r '
    .php_effective as $php
    | if $php.active_profile == null then
        "PHP: nenhum perfil ativo"
      else
        "PHP: perfil \"\($php.active_profile)\""
      end
' <<<"$masked_model_json"

jq -r '
    .php_effective as $php
    | .php_origins as $origins
    | def value_label: if type == "string" then . else tojson end;
    (
        ["DIRETIVA", "VALOR", "ORIGEM"],
        (["memory_limit", "upload_max_filesize", "post_max_size", "max_execution_time", "max_input_time", "max_input_vars"][]
            | [., ($php[.] | value_label), ($origins[.] // "-")]),
        ($php.fpm | to_entries[] | ["fpm." + .key, (.value | value_label), ($origins["fpm." + .key] // "-")]),
        ($php.ini | to_entries[] | ["ini." + .key, (.value | value_label), ($origins["ini." + .key] // "-")]),
        ["nginx.client_max_body_size", .nginx.client_max_body_size, "= post_max_size"]
    )
    | @tsv
' <<<"$masked_model_json" | column -t -s $'\t'
