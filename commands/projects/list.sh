# List resolved projects and services in the current environment

requires_nw_project

manifest_file="$(refresh_nw_dev_manifest)"

output_format="${usage_format:-table}"

if [[ "$output_format" == "json" ]]; then
    cat "$manifest_file"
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

    [
        ["ROLE", "NAME", "TYPE", "HOST PATH", "CONTAINER PATH", "CONFIG", "DEV SOURCE", "SERVICES"],
        (
            [ .active_project ] + .mapped_projects
            | map([
                .role,
                .name,
                .kind,
                .host_path,
                .container_path,
                (if .has_nw_dev_yml then "yes" else "no" end),
                .dev_source,
                services_label
            ])
        )[]
    ]
    | @tsv
' "$manifest_file" | column -t -s $'\t'
