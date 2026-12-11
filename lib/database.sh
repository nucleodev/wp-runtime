#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_DATABASE_LOADED:-}" ]] && return 0
__WPR_LIB_DATABASE_LOADED=1

###
## Engine-agnostic database layer used by the "db:*" commands.
##
## Each supported engine is mapped to a driver implemented in "lib/database/<driver>.sh". A driver must define:
##
##   wpr_db_driver_<driver>_load_context <model_file>
##       Resolve and export everything the driver needs to connect, such as credentials. It must also set
##       "$WPR_DB__SERVICE" and "$WPR_DB__NAME" when the "--service" or "--database" flags were not given, using
##       the engine's defaults, and may change the dump settings below.
##   wpr_db_driver_<driver>_export
##       Write a dump of "$WPR_DB__NAME" to stdout, in the engine's dump format.
##   wpr_db_driver_<driver>_import
##       Read a dump in the engine's dump format from stdin and apply it to "$WPR_DB__NAME".
##   wpr_db_driver_<driver>_reset
##       Drop and recreate "$WPR_DB__NAME", leaving it empty and accessible to the users that used it.
##       Not needed when "$WPR_DB__IMPORT_REPLACES" is true.
##
## Optional:
##
##   wpr_db_driver_<driver>_validate
##       Read a dump from stdin and fail when the driver cannot import it, without changing anything. "db:import"
##       runs it before "reset". It may stop reading early.
##   wpr_db_driver_<driver>_wait_ready [timeout_seconds]
##       Block until the server accepts connections. Called after the service is found running.
##
## Drivers run their client tools inside the database service container through "wpr_db_service_exec", so no
## database client is required on the host. Compression and file handling stay in the commands, so drivers only
## deal with uncompressed dump streams.
##
## Connection context shared by every driver (exported by "load_wpr_db_context"):
##   WPR_DB__ENGINE   Engine from the "--engine" flag (default: mariadb), e.g. mariadb, mysql, postgres.
##   WPR_DB__DRIVER   Driver resolved from the engine, e.g. mysql, postgres.
##   WPR_DB__SERVICE  Compose service from the "--service" flag, or the driver's default when omitted.
##   WPR_DB__NAME     Target database from the "--database" flag, or the driver's default when omitted.
##
## Dump settings, with defaults suited to plain SQL dumps, that a driver may change in "load_context":
##   WPR_DB__DUMP_EXTENSION  Extension of the generated dump file names (default: sql).
##   WPR_DB__IMPORT_REPLACES Whether "import" always replaces the whole database (default: false). When true, the
##                           commands skip "reset" and reject "--no-reset".
##
## Set by "db:export" before calling "export", so a driver with more than one dump format can pick one:
##   WPR_DB__DUMP_FILE       Target file name, including any compression extension, or "-" for stdout.
##
## Any other connection value (users, passwords, charset...) is specific to a driver and documented in its file.
###

###
## Map a configured engine name to its driver name.
###
resolve_wpr_db_driver() {
    local engine="${1:-}"

    case "${engine,,}" in
        mariadb | mysql)
            echo "mysql"
            ;;
        postgres | postgresql | pgsql)
            echo "postgres"
            ;;
        sqlsrv | mssql | sqlserver)
            echo "sqlsrv"
            ;;
        *)
            echo "Engine de banco de dados não suportada: \"$engine\"" >&2
            echo "Engines suportadas: mariadb, mysql, postgres, sqlsrv" >&2
            return 2
            ;;
    esac
}
export -f resolve_wpr_db_driver

###
## Resolve the database connection context from the command flags and the model file, and load the matching driver.
###
load_wpr_db_context() {
    local model_file="${1:-}"
    local driver_file

    if [[ -z "$model_file" || ! -f "$model_file" ]]; then
        echo "Manifesto do wp-runtime não encontrado: $model_file" >&2
        return 2
    fi

    WPR_DB__ENGINE="${usage_engine:-mariadb}"
    WPR_DB__DRIVER="$(resolve_wpr_db_driver "$WPR_DB__ENGINE")" || return $?
    WPR_DB__SERVICE="${usage_service:-}"
    WPR_DB__NAME="${usage_database:-}"
    WPR_DB__DUMP_EXTENSION="sql"
    WPR_DB__IMPORT_REPLACES="false"
    export WPR_DB__ENGINE WPR_DB__DRIVER WPR_DB__SERVICE WPR_DB__NAME WPR_DB__DUMP_EXTENSION WPR_DB__IMPORT_REPLACES

    driver_file="$_WPR_DIR/lib/database/$WPR_DB__DRIVER.sh"
    if [[ ! -f "$driver_file" ]]; then
        echo "A engine \"$WPR_DB__ENGINE\" ainda não possui suporte aos comandos de banco de dados." >&2
        return 2
    fi

    # shellcheck source=/dev/null
    source "$driver_file"

    wpr_db_call load_context "$model_file" || return $?

    if [[ -z "$WPR_DB__SERVICE" ]]; then
        echo "Não foi possível determinar o serviço do banco de dados. Informe-o com --service." >&2
        return 2
    elif [[ -z "$WPR_DB__NAME" ]]; then
        echo "Não foi possível determinar o banco de dados. Informe-o com --database." >&2
        return 2
    fi
}
export -f load_wpr_db_context

###
## Call an operation of the loaded driver.
###
wpr_db_call() {
    local operation="${1:?Informe a operação do driver}"
    local function_name="wpr_db_driver_${WPR_DB__DRIVER:?Contexto de banco de dados não carregado}_${operation}"
    shift

    if ! declare -F "$function_name" >/dev/null; then
        echo "O driver \"$WPR_DB__DRIVER\" não implementa a operação \"$operation\"." >&2
        return 2
    fi

    "$function_name" "$@"
}
export -f wpr_db_call

###
## Stop execution unless the database service is running and accepting connections.
###
requires_wpr_db_service_running() {
    local running_services

    # Commands that do not stream data read from /dev/null, so they never consume a dump piped into the caller.
    # Stderr is kept visible: it carries the image build progress and the real error when Compose fails.
    if ! running_services="$(run_wpr docker:compose ps --status running --services </dev/null)"; then
        echo "Erro: não foi possível consultar os serviços do Docker Compose." >&2
        exit 1
    fi

    if ! grep -Fxq "$WPR_DB__SERVICE" <<<"$running_services"; then
        echo "Erro: o serviço de banco de dados \"$WPR_DB__SERVICE\" não está em execução." >&2
        echo "Inicie o ambiente com \"wpr up\" em outro terminal e tente novamente." >&2
        exit 1
    fi

    if declare -F "wpr_db_driver_${WPR_DB__DRIVER}_wait_ready" >/dev/null; then
        wpr_db_call wait_ready </dev/null || exit 1
    fi
}
export -f requires_wpr_db_service_running

###
## Run a command inside the database service container, keeping stdin/stdout as plain streams.
##
## Usage: wpr_db_service_exec [--env NAME=VALUE]... -- <command> [args...]
##
## Values passed with "--env" are forwarded by name only, so secrets do not appear in the host process list.
###
# Runs in a subshell, so the exported secrets never reach the caller or its other child processes.
wpr_db_service_exec() (
    local -a env_names=()
    local -a exec_args=()
    local env_name

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --env)
                env_name="${2%%=*}"
                export "${env_name}=${2#*=}"
                env_names+=("$env_name")
                shift 2
                ;;
            --)
                shift
                break
                ;;
            *)
                break
                ;;
        esac
    done

    for env_name in "${env_names[@]}"; do
        exec_args+=(-e "$env_name")
    done

    run_wpr docker:compose exec -T "${exec_args[@]}" "$WPR_DB__SERVICE" "$@"
)
export -f wpr_db_service_exec

###
## Print the environment of the database service, as resolved by Compose, as a JSON object.
##
## Reads the Compose configuration, so it works before the service is running.
###
get_wpr_db_service_environment_json() {
    local config_json

    if ! config_json="$(run_wpr docker:compose config --format json </dev/null)"; then
        echo "Erro: não foi possível ler a configuração do Docker Compose." >&2
        return 1
    fi

    if ! jq -e . <<<"$config_json" >/dev/null 2>&1; then
        echo "Erro: a configuração do Docker Compose não retornou um JSON válido." >&2
        return 1
    fi

    if ! jq -e --arg service "$WPR_DB__SERVICE" '.services | has($service)' <<<"$config_json" >/dev/null; then
        echo "Erro: o serviço \"$WPR_DB__SERVICE\" não foi encontrado na configuração do Docker Compose." >&2
        return 1
    fi

    # "docker compose config" escapes each literal "$" in values as "$$": undo it, so passwords reach the clients as set.
    jq -c --arg service "$WPR_DB__SERVICE" '
        .services[$service].environment // {}
        | map_values(if type == "string" then gsub("\\$\\$"; "$") else . end)
    ' <<<"$config_json"
}
export -f get_wpr_db_service_environment_json

###
## Detect the compression format of a dump file from its name.
###
detect_wpr_db_dump_compression() {
    local file="${1:-}"

    case "${file,,}" in
        *.gz) echo "gzip" ;;
        *.zst) echo "zstd" ;;
        *) echo "none" ;;
    esac
}
export -f detect_wpr_db_dump_compression

###
## Ensure the tool for a compression format is installed, exiting when it is missing.
###
requires_wpr_db_dump_codec() {
    local compression="${1:-none}"

    case "$compression" in
        none) ;;
        gzip) check_dependency "gzip" "Instale o gzip na sua máquina." "exit" ;;
        zstd) check_dependency "zstd" "Instale o zstd na sua máquina." "exit" ;;
        *)
            echo "Formato de compressão não suportado: $compression" >&2
            exit 2
            ;;
    esac
}
export -f requires_wpr_db_dump_codec

###
## Check that a dump can be read before anything destructive happens: the decompressor is installed and, for a
## file ("-" means stdin, which cannot be checked in advance), that it is not empty and its archive is intact.
###
requires_wpr_db_dump_readable() {
    local file="${1:?Informe o arquivo de dump}"
    local compression="${2:-none}"

    requires_wpr_db_dump_codec "$compression"

    [[ "$file" == "-" ]] && return 0

    if [[ -f "$file" && ! -s "$file" ]]; then
        echo "Erro: o arquivo de dump está vazio: $file" >&2
        exit 1
    fi

    local -a test_command=()
    case "$compression" in
        gzip) test_command=(gzip -t) ;;
        zstd) test_command=(zstd -t -q) ;;
        *) return 0 ;;
    esac

    echo "Verificando a integridade de \"$file\"..." >&2
    if ! "${test_command[@]}" -- "$file" >/dev/null; then
        echo "Erro: o arquivo de dump está corrompido ou não é um arquivo $compression válido: $file" >&2
        exit 1
    fi
}
export -f requires_wpr_db_dump_readable

###
## Check that the start of a dump (a sample file) looks like a SQL script. Engine clients cannot validate a script
## without running it, so this only rejects files in another format:
##   - files that start with the signature of a known binary format (another engine's dump, a compressed file);
##   - NUL bytes, which SQL dumps never contain: mysqldump writes them as "\0" and PostgreSQL text cannot hold them.
## Other control characters are allowed, since dumps may carry them raw inside string values.
###
requires_wpr_db_dump_sample_text() {
    local sample="${1:?Informe o arquivo de amostra}"
    local signature
    local nul_bytes

    if [[ ! -s "$sample" ]]; then
        echo "Erro: o dump está vazio." >&2
        return 1
    fi

    signature="$(head -c 4 "$sample" | od -An -tx1 | tr -d ' \n')"
    case "$signature" in
        5047444d)
            echo "Erro: o dump é um arquivo do pg_dump (formato custom): use --engine postgres." >&2
            return 1
            ;;
        54415045)
            echo "Erro: o dump é um backup do SQL Server (.bak): use --engine sqlsrv." >&2
            return 1
            ;;
        1f8b* | 28b52ffd)
            echo "Erro: o dump está compactado, mas o nome do arquivo não termina em .gz ou .zst." >&2
            return 1
            ;;
    esac

    nul_bytes="$(LC_ALL=C tr -dc '\000' <"$sample" | wc -c)"
    if [[ "$nul_bytes" -gt 0 ]]; then
        echo "Erro: o dump não é um arquivo SQL de texto (contém dados binários)." >&2
        return 1
    fi
}
export -f requires_wpr_db_dump_sample_text

###
## Fail when the start of a dump (a sample file) has a line matching the extended regular expression, which
## identifies a SQL dump made by another engine's tool.
##
## Usage: requires_wpr_db_dump_not_from <sample_file> <regex> <engine> <engine_flag>
###
requires_wpr_db_dump_not_from() {
    local sample="${1:?Informe o arquivo de amostra}"
    local regex="${2:?Informe a expressão}"
    local engine="${3:?Informe a engine}"
    local engine_flag="${4:?Informe a opção da engine}"

    if LC_ALL=C grep -E -q -m 1 -- "$regex" "$sample"; then
        echo "Erro: o dump foi gerado pelo $engine: use --engine $engine_flag." >&2
        return 1
    fi
}
export -f requires_wpr_db_dump_not_from

###
## Fail when a dump switches to another database, so "db:import" never empties the target and then writes the data
## elsewhere. Reads the sample file and then the rest of the dump from stdin, and stops at the first line that
## matches the extended regular expression.
##
## A SQL script cannot be parsed line by line (routine bodies and literals keep their line breaks), so the
## expression must match the exact statements the engine's dump tools write to switch database, which ordinary
## SQL code and data do not produce. A script written by hand that switches database in another form is not caught.
##
## Usage: requires_wpr_db_dump_single_database <sample_file> <regex> <hint>
###
requires_wpr_db_dump_single_database() (
    local sample="${1:?Informe o arquivo de amostra}"
    local regex="${2:?Informe a expressão}"
    local hint="${3:-}"
    local match

    # grep stops at the first match, so the writer may get SIGPIPE: only grep's result matters.
    set +o pipefail
    match="$({ cat "$sample" && cat; } 2>/dev/null | LC_ALL=C grep -E -m 1 -- "$regex")" || true

    if [[ -n "$match" ]]; then
        echo "Erro: o dump troca de banco de dados (\"${match:0:80}\")." >&2
        echo "A importação o aplicaria em outro banco, e não em \"$WPR_DB__NAME\"." >&2
        if [[ -n "$hint" ]]; then
            echo "$hint" >&2
        fi
        return 1
    fi
)
export -f requires_wpr_db_dump_single_database

###
## Compress (mode "compress") or decompress (mode "decompress") a stream from stdin to stdout.
###
wpr_db_dump_codec() {
    local mode="${1:?Informe o modo: compress ou decompress}"
    local compression="${2:-none}"
    local -a codec_args=()

    [[ "$mode" == "decompress" ]] && codec_args+=(-d)

    case "$compression" in
        none)
            cat
            ;;
        gzip)
            requires_wpr_db_dump_codec "$compression"
            gzip "${codec_args[@]}" -c
            ;;
        zstd)
            requires_wpr_db_dump_codec "$compression"
            zstd "${codec_args[@]}" -q -c
            ;;
        *)
            echo "Formato de compressão não suportado: $compression" >&2
            return 2
            ;;
    esac
}
export -f wpr_db_dump_codec
