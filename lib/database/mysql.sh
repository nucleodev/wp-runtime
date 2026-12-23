#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_DATABASE_MYSQL_LOADED:-}" ]] && return 0
__WPR_LIB_DATABASE_MYSQL_LOADED=1

###
## Database driver for MariaDB and MySQL.
##
## The client tools run inside the database service container. MariaDB images ship "mariadb"/"mariadb-dump" and
## MySQL images ship "mysql"/"mysqldump", so the binary is resolved inside the container at run time.
## The password is passed through MYSQL_PWD, which both clients support.
##
## Driver-specific context (exported by "wpr_db_driver_mysql_load_context"):
##   WPR_DB__CHARSET         Default charset of the database created by "reset" (wordpress.db_charset).
##   WPR_DB__ADMIN_USER      Administrative user used for every operation ("root").
##   WPR_DB__ADMIN_PASSWORD  Administrative user password, as the container actually received it: the service's
##                           MARIADB_ROOT_PASSWORD (or MYSQL_ROOT_PASSWORD) resolved by Compose, or empty when the
##                           service allows an empty root password. Random and file-based (*_FILE) root passwords
##                           cannot be read, so they are rejected. When the service sets none of these,
##                           mariadb.root_password is used, falling back to "root" like the base Compose file does.
##
## Without "--service", the "mariadb" service from the base Compose file is used. Without "--database", the target
## is the WordPress database (wordpress.db_name).
###

wpr_db_driver_mysql_load_context() {
    local model_file="${1:?Provide the manifest file}"
    local service_env_json

    if [[ -z "$WPR_DB__SERVICE" ]]; then
        WPR_DB__SERVICE="mariadb"
    fi

    if [[ -z "$WPR_DB__NAME" ]]; then
        WPR_DB__NAME="$(jq -r '.wordpress.db_name // empty' "$model_file")"
    fi

    WPR_DB__CHARSET="$(jq -r '.wordpress.db_charset // "utf8mb4"' "$model_file")"
    WPR_DB__ADMIN_USER="root"

    # Read the password from the service environment, so it always matches the running container, whichever
    # Compose file defines the service (the base one turns an empty mariadb.root_password into "root").
    service_env_json="$(get_wpr_db_service_environment_json)" || return $?
    # Like the image entrypoint, use the first non-empty value: an empty MARIADB_ROOT_PASSWORD falls back to
    # MYSQL_ROOT_PASSWORD, and a key passed through without a value (null) counts as unset.
    if jq -e '[.MARIADB_ROOT_PASSWORD, .MYSQL_ROOT_PASSWORD] | any(. != null and . != "")' \
        <<<"$service_env_json" >/dev/null; then
        WPR_DB__ADMIN_PASSWORD="$(jq -r '[.MARIADB_ROOT_PASSWORD, .MYSQL_ROOT_PASSWORD]
            | map(select(. != null and . != "")) | first' <<<"$service_env_json")"
    elif jq -e '[.MARIADB_ALLOW_EMPTY_ROOT_PASSWORD, .MYSQL_ALLOW_EMPTY_PASSWORD] | any(. != null and . != "")' \
        <<<"$service_env_json" >/dev/null; then
        # The image accepts any non-empty value to allow an empty root password.
        WPR_DB__ADMIN_PASSWORD=""
    elif jq -e '[.MARIADB_RANDOM_ROOT_PASSWORD, .MYSQL_RANDOM_ROOT_PASSWORD, .MARIADB_ROOT_PASSWORD_FILE,
        .MYSQL_ROOT_PASSWORD_FILE] | any(. != null and . != "")' <<<"$service_env_json" >/dev/null; then
        echo "Error: the \"$WPR_DB__SERVICE\" service uses a random or file-based root password," >&2
        echo "which wp-runtime cannot read. Set MARIADB_ROOT_PASSWORD on the service." >&2
        return 2
    else
        WPR_DB__ADMIN_PASSWORD="$(jq -r '.mariadb.root_password // "" | select(. != "") // "root"' "$model_file")"
    fi
    export WPR_DB__SERVICE WPR_DB__NAME WPR_DB__CHARSET WPR_DB__ADMIN_USER WPR_DB__ADMIN_PASSWORD
}
export -f wpr_db_driver_mysql_load_context

###
## Run a MariaDB/MySQL client tool in the database container as the administrative user.
##
## Usage: wpr_db_driver_mysql_run <client|dump> [args...]
###
wpr_db_driver_mysql_run() {
    local tool="${1:?Provide the tool: client or dump}"
    shift

    # shellcheck disable=SC2016 # Expanded by the container shell
    wpr_db_service_exec --env "MYSQL_PWD=$WPR_DB__ADMIN_PASSWORD" -- sh -c '
        case "$1" in
            client) candidates="mariadb mysql" ;;
            dump) candidates="mariadb-dump mysqldump" ;;
        esac
        shift

        for candidate in $candidates; do
            if command -v "$candidate" >/dev/null 2>&1; then
                exec "$candidate" "$@"
            fi
        done

        echo "No MariaDB/MySQL client found in the container (looked for: $candidates)." >&2
        exit 127
    ' sh "$tool" --user="$WPR_DB__ADMIN_USER" "$@"
}
export -f wpr_db_driver_mysql_run

###
## Wait until the server is ready and accepts the administrative user.
##
## Readiness is checked over TCP on purpose: on its first start, the image entrypoint runs a temporary server with
## "--skip-networking", initializes the database and restarts it. Only the final server listens on TCP. "ping"
## succeeds even when the login is refused, so it does not depend on which hosts root may log in from.
## The login is then checked over the local socket, which every operation uses, and a refusal fails at once.
###
wpr_db_driver_mysql_wait_ready() {
    local timeout="${1:-60}"

    # shellcheck disable=SC2016 # Expanded by the container shell
    wpr_db_service_exec --env "MYSQL_PWD=$WPR_DB__ADMIN_PASSWORD" -- sh -c '
        client="$(command -v mariadb || command -v mysql)" \
            && admin="$(command -v mariadb-admin || command -v mysqladmin)" || {
            echo "No MariaDB/MySQL client found in the container." >&2
            exit 127
        }

        elapsed=0
        until "$admin" ping --protocol=TCP --host=127.0.0.1 --user="$1" >/dev/null 2>&1; do
            if [ "$elapsed" -ge "$2" ]; then
                echo "The database server did not become available within $2 seconds." >&2
                exit 1
            fi
            [ "$elapsed" -eq 0 ] && echo "Waiting for the database server to become available..." >&2
            sleep 1
            elapsed=$((elapsed + 1))
        done

        if ! output="$("$client" --user="$1" --execute="SELECT 1" 2>&1 >/dev/null)"; then
            echo "Error: unable to log in to the server as \"$1\":" \
                "$(printf "%s\n" "$output" | grep -m 1 ERROR)" >&2
            echo "Check the service root password (MARIADB_ROOT_PASSWORD or mariadb.root_password)." >&2
            exit 1
        fi
    ' sh "$WPR_DB__ADMIN_USER" "$timeout"
}
export -f wpr_db_driver_mysql_wait_ready

###
## Quote an identifier for use in SQL statements.
###
wpr_db_driver_mysql_quote_identifier() {
    local identifier="${1:-}"

    # shellcheck disable=SC2016 # Backticks are literal identifier quotes
    printf '`%s`' "${identifier//\`/\`\`}"
}
export -f wpr_db_driver_mysql_quote_identifier

# Dumps always travel as utf8mb4, whatever wordpress.db_charset says: WordPress upgrades its tables to utf8mb4 even
# when DB_CHARSET is "utf8", and a 3-byte "utf8" connection would turn 4-byte characters (emoji) into "?".
# WPR_DB__CHARSET only sets the default charset of the database created by "reset".
WPR_DB_DRIVER_MYSQL_DUMP_CHARSET="utf8mb4"
export WPR_DB_DRIVER_MYSQL_DUMP_CHARSET

wpr_db_driver_mysql_export() {
    # Dump only the application database, without "CREATE DATABASE"/"USE", so it can be restored under any name.
    # "--hex-blob" writes binary columns as hexadecimal, so the dump is plain text that survives any tool.
    wpr_db_driver_mysql_run dump \
        --default-character-set="$WPR_DB_DRIVER_MYSQL_DUMP_CHARSET" \
        --single-transaction \
        --quick \
        --hex-blob \
        --routines \
        --triggers \
        --events \
        --no-tablespaces \
        "$WPR_DB__NAME"
}
export -f wpr_db_driver_mysql_export

###
## Check, before anything is changed, that the dump read from stdin looks like SQL text for a single database. The
## client tools have no way to validate a script without running it, so this only rejects binary files (such as a
## "pg_dump" archive or a SQL Server backup given to the wrong engine) and dumps that switch database.
###
# Runs in a subshell, so the EXIT trap only removes the sample file.
wpr_db_driver_mysql_validate() (
    local sample

    sample="$(mktemp)"
    # shellcheck disable=SC2064 # Expand the path now
    trap "rm -f '$sample'" EXIT
    head -c 65536 >"$sample"

    requires_wpr_db_dump_sample_text "$sample" || return 1
    requires_wpr_db_dump_not_from "$sample" '^-- PostgreSQL database dump' "PostgreSQL" "postgres" || return 1

    # mysqldump/mariadb-dump --databases and --all-databases write, before each database:
    #   CREATE DATABASE /*!32312 IF NOT EXISTS*/ `name` ...;
    #   USE `name`;
    # shellcheck disable=SC2016 # Backticks are literal identifier quotes in the expression
    requires_wpr_db_dump_single_database "$sample" '^(USE `.*`;$|CREATE DATABASE /\*!32312 IF NOT EXISTS\*/ `)' \
        "Generate the dump without --databases/--all-databases, or remove its CREATE DATABASE and USE lines."
)
export -f wpr_db_driver_mysql_validate

wpr_db_driver_mysql_import() {
    wpr_db_driver_mysql_run client \
        --default-character-set="$WPR_DB_DRIVER_MYSQL_DUMP_CHARSET" \
        "$WPR_DB__NAME"
}
export -f wpr_db_driver_mysql_import

wpr_db_driver_mysql_reset() {
    local database
    local charset

    database="$(wpr_db_driver_mysql_quote_identifier "$WPR_DB__NAME")"

    if [[ ! "$WPR_DB__CHARSET" =~ ^[A-Za-z0-9_]+$ ]]; then
        echo "Invalid charset: $WPR_DB__CHARSET" >&2
        return 2
    fi
    charset="$WPR_DB__CHARSET"

    # Privileges granted on "<database>.*" survive DROP DATABASE, so existing users keep their access.
    wpr_db_driver_mysql_run client --execute="
        DROP DATABASE IF EXISTS $database;
        CREATE DATABASE $database CHARACTER SET $charset;
    "
}
export -f wpr_db_driver_mysql_reset
