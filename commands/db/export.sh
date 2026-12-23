#!/usr/bin/env bash
set -Eeuo pipefail

# Export the project database to a dump file

requires_wpr_project

model_file="$(mktemp)"
partial_file=""
trap 'rm -f "$model_file" ${partial_file:+"$partial_file"}' EXIT

build_wpr_model_file "$model_file"
load_wpr_db_context "$model_file"

output_file="${usage_file:-}"

if [[ -z "$output_file" ]]; then
    output_file="${_WPR_PROJECT_NAME}-${WPR_DB__NAME}-$(date +%Y%m%d-%H%M%S).${WPR_DB__DUMP_EXTENSION}"

    if is_true "${usage_gzip:-}"; then
        output_file+=".gz"
    fi
fi

if [[ "$output_file" == "-" ]]; then
    compression="none"
    if is_true "${usage_gzip:-}"; then
        compression="gzip"
    fi
else
    compression="$(detect_wpr_db_dump_compression "$output_file")"

    if [[ -e "$output_file" ]] && ! is_true "${usage_force:-}"; then
        echo "Error: the file \"$output_file\" already exists. Use --force to overwrite it." >&2
        exit 1
    fi
fi

requires_wpr_db_service_running

WPR_DB__DUMP_FILE="$output_file"
export WPR_DB__DUMP_FILE

if [[ "$output_file" == "-" ]]; then
    wpr_db_call export </dev/null | wpr_db_dump_codec compress "$compression"
    exit 0
fi

echo "Exporting the \"$WPR_DB__NAME\" database ($WPR_DB__ENGINE) to \"$output_file\"..." >&2

# Write to a temporary file next to the target, so a failed export never leaves a truncated dump behind.
mkdir -p "$(dirname -- "$output_file")"
partial_file="$(mktemp "$(dirname -- "$output_file")/.$(basename -- "$output_file").XXXXXX")"

wpr_db_call export </dev/null | wpr_db_dump_codec compress "$compression" >"$partial_file"
# mktemp creates the file as 0600: give it the mode a plain redirect would, following the umask.
chmod "$(printf '%o' $((0666 & ~8#$(umask))))" "$partial_file"
mv -f "$partial_file" "$output_file"
partial_file=""

echo "Database exported successfully: $output_file" >&2
