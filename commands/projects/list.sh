#!/usr/bin/env bash
set -Eeuo pipefail

# List resolved projects and services in the current environment

requires_wpr_project

model_file="$(mktemp)"
trap 'rm -f "$model_file"' EXIT
build_wpr_model_file "$model_file"

output_format="${usage_format:-table}"

if [[ "$output_format" == "json" ]]; then
    cat "$model_file"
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
' "$model_file" | column -t -s $'\t'
