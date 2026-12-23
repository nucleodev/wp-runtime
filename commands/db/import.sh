#!/usr/bin/env bash
set -Eeuo pipefail

# Import a dump file into the project database, replacing its current contents

requires_wpr_project

model_file="$(mktemp)"
spool_file=""
trap 'rm -f "$model_file" ${spool_file:+"$spool_file"}' EXIT

build_wpr_model_file "$model_file"
load_wpr_db_context "$model_file"

input_file="${usage_file:?Provide the dump file}"

if [[ "$input_file" == "-" ]]; then
    compression="none"
    if is_true "${usage_gzip:-}"; then
        compression="gzip"
    fi
else
    if [[ ! -f "$input_file" ]]; then
        echo "Error: file not found: $input_file" >&2
        exit 1
    fi

    compression="$(detect_wpr_db_dump_compression "$input_file")"
fi

reset_database="true"
if is_true "$WPR_DB__IMPORT_REPLACES"; then
    if is_true "${usage_no_reset:-}"; then
        echo "Error: the \"$WPR_DB__ENGINE\" engine always replaces the whole database on import." >&2
        echo "The --no-reset option is not supported." >&2
        exit 2
    fi

    # The import itself replaces the database, so there is nothing to reset beforehand.
    reset_database="false"
elif is_true "${usage_no_reset:-}"; then
    reset_database="false"
fi

# Save stdin to a file first, so it can be checked before the reset like any other dump.
if [[ "$input_file" == "-" ]]; then
    requires_wpr_db_dump_codec "$compression"
    spool_file="$(mktemp)"
    echo "Reading the dump from standard input..." >&2
    cat >"$spool_file"
    input_file="$spool_file"
fi

# Fail before the confirmation and the reset, so an unreadable dump never leaves the database empty.
requires_wpr_db_dump_readable "$input_file" "$compression"

requires_wpr_db_service_running

if declare -F "wpr_db_driver_${WPR_DB__DRIVER}_validate" >/dev/null; then
    echo "Validating the dump..." >&2
    # The validation may stop reading early, so only its own status matters.
    if ! { wpr_db_dump_codec decompress "$compression" <"$input_file" 2>/dev/null || true; } \
        | wpr_db_call validate; then
        echo "Error: the dump cannot be imported with the \"$WPR_DB__ENGINE\" engine. Nothing was changed." >&2
        exit 1
    fi
fi

if ! is_true "${usage_yes:-}"; then
    if is_true "$reset_database" || is_true "$WPR_DB__IMPORT_REPLACES"; then
        echo "This will erase all current contents of the \"$WPR_DB__NAME\" database ($WPR_DB__ENGINE)" \
            "before the import." >&2
    else
        if [[ -n "$spool_file" ]]; then
            import_source="standard input"
        else
            import_source="\"$input_file\""
        fi
        echo "This will import $import_source over the current contents of the \"$WPR_DB__NAME\" database" \
            "($WPR_DB__ENGINE)." >&2
    fi

    # Read the answer from the terminal, since stdin was the dump itself when "-" is given.
    if ! { exec 3</dev/tty; } 2>/dev/null; then
        echo "Error: unable to ask for confirmation. Use --yes to confirm." >&2
        exit 1
    fi
    read -r -u 3 -p "Continue? [y/N] " confirm
    exec 3<&-

    if [[ "${confirm,,}" != "y" ]]; then
        echo "Cancelled" >&2
        exit 0
    fi
fi

if is_true "$reset_database"; then
    echo "Recreating the \"$WPR_DB__NAME\" database..." >&2
    wpr_db_call reset </dev/null
fi

if [[ -n "$spool_file" ]]; then
    echo "Importing standard input into the \"$WPR_DB__NAME\" database..." >&2
else
    echo "Importing \"$input_file\" into the \"$WPR_DB__NAME\" database..." >&2
fi

if ! wpr_db_dump_codec decompress "$compression" <"$input_file" | wpr_db_call import; then
    if is_true "$reset_database"; then
        echo "Error: the import failed. The \"$WPR_DB__NAME\" database was recreated and may be empty or" \
            "incomplete." >&2
    else
        echo "Error: the import failed." >&2
    fi
    exit 1
fi

echo "Database imported successfully." >&2
