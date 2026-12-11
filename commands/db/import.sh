#!/usr/bin/env bash
set -Eeuo pipefail

# Import a dump file into the project database, replacing its current contents

requires_wpr_project

model_file="$(mktemp)"
spool_file=""
trap 'rm -f "$model_file" ${spool_file:+"$spool_file"}' EXIT

build_wpr_model_file "$model_file"
load_wpr_db_context "$model_file"

input_file="${usage_file:?Informe o arquivo de dump}"

if [[ "$input_file" == "-" ]]; then
    compression="none"
    if is_true "${usage_gzip:-}"; then
        compression="gzip"
    fi
else
    if [[ ! -f "$input_file" ]]; then
        echo "Erro: arquivo não encontrado: $input_file" >&2
        exit 1
    fi

    compression="$(detect_wpr_db_dump_compression "$input_file")"
fi

reset_database="true"
if is_true "$WPR_DB__IMPORT_REPLACES"; then
    if is_true "${usage_no_reset:-}"; then
        echo "Erro: a engine \"$WPR_DB__ENGINE\" sempre substitui o banco inteiro na importação." >&2
        echo "A opção --no-reset não é suportada." >&2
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
    echo "Lendo o dump da entrada padrão..." >&2
    cat >"$spool_file"
    input_file="$spool_file"
fi

# Fail before the confirmation and the reset, so an unreadable dump never leaves the database empty.
requires_wpr_db_dump_readable "$input_file" "$compression"

requires_wpr_db_service_running

if declare -F "wpr_db_driver_${WPR_DB__DRIVER}_validate" >/dev/null; then
    echo "Validando o dump..." >&2
    # The validation may stop reading early, so only its own status matters.
    if ! { wpr_db_dump_codec decompress "$compression" <"$input_file" 2>/dev/null || true; } \
        | wpr_db_call validate; then
        echo "Erro: o dump não pode ser importado com a engine \"$WPR_DB__ENGINE\". Nada foi alterado." >&2
        exit 1
    fi
fi

if ! is_true "${usage_yes:-}"; then
    if is_true "$reset_database" || is_true "$WPR_DB__IMPORT_REPLACES"; then
        echo "Isso apagará todo o conteúdo atual do banco \"$WPR_DB__NAME\" ($WPR_DB__ENGINE) antes da importação." \
            >&2
    else
        echo "Isso importará \"${usage_file}\" sobre o conteúdo atual do banco \"$WPR_DB__NAME\" ($WPR_DB__ENGINE)." >&2
    fi

    # Read the answer from the terminal, since stdin was the dump itself when "-" is given.
    if ! { exec 3</dev/tty; } 2>/dev/null; then
        echo "Erro: não foi possível solicitar confirmação. Use --yes para confirmar." >&2
        exit 1
    fi
    read -r -u 3 -p "Continuar? [y/N] " confirm
    exec 3<&-

    if [[ "${confirm,,}" != "y" ]]; then
        echo "Cancelado" >&2
        exit 0
    fi
fi

if is_true "$reset_database"; then
    echo "Recriando o banco \"$WPR_DB__NAME\"..." >&2
    wpr_db_call reset </dev/null
fi

if [[ -n "$spool_file" ]]; then
    echo "Importando a entrada padrão no banco \"$WPR_DB__NAME\"..." >&2
else
    echo "Importando \"$input_file\" no banco \"$WPR_DB__NAME\"..." >&2
fi

if ! wpr_db_dump_codec decompress "$compression" <"$input_file" | wpr_db_call import; then
    if is_true "$reset_database"; then
        echo "Erro: a importação falhou. O banco \"$WPR_DB__NAME\" foi recriado e pode estar vazio ou incompleto." >&2
    else
        echo "Erro: a importação falhou." >&2
    fi
    exit 1
fi

echo "Banco de dados importado com sucesso." >&2
