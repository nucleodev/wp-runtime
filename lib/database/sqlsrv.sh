#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_DATABASE_SQLSRV_LOADED:-}" ]] && return 0
__WPR_LIB_DATABASE_SQLSRV_LOADED=1

###
## Database driver for Microsoft SQL Server.
##
## SQL Server is not part of the base Compose file: the project provides the service in its own Compose file, using
## the official "mcr.microsoft.com/mssql/server" image. The credentials are read from that service's environment.
##
## SQL Server has no tool in its image that writes a SQL script dump, so this driver uses native backups instead:
## "export" streams a full COPY_ONLY backup (.bak) and "import" restores one, replacing the whole database. The
## backup file only exists inside the container while the command runs. Restored data and log files are placed in
## the server's default directories, under names derived from the target database.
##
## The client is "sqlcmd" from the image ("/opt/mssql-tools18" or "/opt/mssql-tools") or from PATH, and the password
## is passed through SQLCMDPASSWORD.
##
## Driver-specific context (exported by "wpr_db_driver_sqlsrv_load_context"):
##   WPR_DB__ADMIN_USER      User for every operation ("sa").
##   WPR_DB__ADMIN_PASSWORD  Its password: MSSQL_SA_PASSWORD, or the legacy SA_PASSWORD.
##
## Without "--service", the "sqlsrv" service is used. The image defines no application database, so "--database" is
## required.
###

wpr_db_driver_sqlsrv_load_context() {
    local service_env_json

    if [[ -z "$WPR_DB__SERVICE" ]]; then
        WPR_DB__SERVICE="sqlsrv"
    fi

    service_env_json="$(get_wpr_db_service_environment_json)" || return $?

    WPR_DB__ADMIN_USER="sa"
    WPR_DB__ADMIN_PASSWORD="$(jq -r '.MSSQL_SA_PASSWORD // .SA_PASSWORD // ""' <<<"$service_env_json")"

    # Without it, sqlcmd would prompt for a password on stdin and fail with an unclear error.
    if [[ -z "$WPR_DB__ADMIN_PASSWORD" ]]; then
        echo "Error: the \"sa\" user password was not found in the \"$WPR_DB__SERVICE\" service." >&2
        echo "Set MSSQL_SA_PASSWORD in the service environment (file-based passwords are not supported)." >&2
        return 2
    fi
    WPR_DB__DUMP_EXTENSION="bak"
    WPR_DB__IMPORT_REPLACES="true"

    export WPR_DB__SERVICE WPR_DB__ADMIN_USER WPR_DB__ADMIN_PASSWORD WPR_DB__DUMP_EXTENSION WPR_DB__IMPORT_REPLACES
}
export -f wpr_db_driver_sqlsrv_load_context

###
## Shell prelude for the scripts run in the container: resolve sqlcmd and define "sql", which runs it as the
## administrative user. "-b" fails on SQL errors and "-x" disables sqlcmd variable substitution in the queries.
###
read -r -d '' __WPR_DB_SQLSRV_PRELUDE <<'SH' || true
if [ -x /opt/mssql-tools18/bin/sqlcmd ]; then
    sqlcmd_bin=/opt/mssql-tools18/bin/sqlcmd
    sqlcmd_trust=-C
elif [ -x /opt/mssql-tools/bin/sqlcmd ]; then
    sqlcmd_bin=/opt/mssql-tools/bin/sqlcmd
    sqlcmd_trust=
elif command -v sqlcmd >/dev/null 2>&1; then
    sqlcmd_bin=sqlcmd
    sqlcmd_trust=-C
else
    echo "No sqlcmd found in the container." >&2
    exit 127
fi

sql() {
    "$sqlcmd_bin" $sqlcmd_trust -S localhost -U "$WPR_SQL_USER" -b -x "$@"
}

# Run "sql" and print its output, or send the output to stderr and fail. sqlcmd writes errors to stdout, so they
# would otherwise be lost when the output is captured.
sql_query() {
    sql_output="$(sql "$@")" || {
        printf '%s\n' "$sql_output" >&2
        return 1
    }
    printf '%s\n' "$sql_output"
}

# Create a temporary directory the SQL Server process can write the backup file to.
make_work_dir() {
    work_dir="$(mktemp -d /tmp/wpr-db.XXXXXX)" || exit 1
    trap 'rm -rf "$work_dir"' EXIT
    chmod 777 "$work_dir"
    backup_file="$work_dir/dump.bak"
}
SH

###
## Wait until the server accepts connections. Arguments: <timeout_seconds>.
###
read -r -d '' __WPR_DB_SQLSRV_WAIT_READY <<'SH' || true
elapsed=0
until output="$(sql -Q "SELECT 1" 2>&1)"; do
    if [ "$elapsed" -ge "$1" ]; then
        echo "The database server did not become available within $1 seconds." >&2
        # sqlcmd writes its errors to stdout: show the last one, e.g. a refused login.
        printf "%s\n" "$output" | tail -n 3 >&2
        exit 1
    fi
    [ "$elapsed" -eq 0 ] && echo "Waiting for the database server to become available..." >&2
    sleep 1
    elapsed=$((elapsed + 1))
done
SH

###
## Write a full backup to stdout. COPY_ONLY keeps the server's own backup chain untouched, and sqlcmd messages go to
## stderr, so stdout carries only the backup bytes.
###
read -r -d '' __WPR_DB_SQLSRV_EXPORT <<'SH' || true
make_work_dir

sql -Q "BACKUP DATABASE $WPR_SQL_DB_IDENT TO DISK = N'$backup_file' WITH COPY_ONLY, INIT, FORMAT" >&2 || exit 1

cat "$backup_file"
SH

###
## Restore a backup read from stdin, replacing the database. Each data/log file in the backup is moved to the server
## default directories under a name derived from the target database, so a backup from another server or database
## can be restored under any name.
###
read -r -d '' __WPR_DB_SQLSRV_IMPORT <<'SH' || true
make_work_dir

cat >"$backup_file" || exit 1
chmod 644 "$backup_file"

default_paths="$(sql_query -h -1 -W -s '|' -Q "SET NOCOUNT ON;
    SELECT CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS nvarchar(4000)),
           CAST(SERVERPROPERTY('InstanceDefaultLogPath') AS nvarchar(4000))")" || exit 1
data_dir="${default_paths%%|*}"
log_dir="${default_paths#*|}"

file_list="$(sql_query -h -1 -W -s '|' -Q "SET NOCOUNT ON; RESTORE FILELISTONLY FROM DISK = N'$backup_file'")" || exit 1

moves="$(printf '%s\n' "$file_list" | awk -F '|' \
    -v db="$WPR_SQL_DB_NAME" -v data_dir="${data_dir%/}" -v log_dir="${log_dir%/}" -v q="'" '
    NF >= 3 && $1 != "" {
        logical = $1
        type = $3
        safe_db = db
        gsub(/[^A-Za-z0-9_]/, "_", safe_db)
        safe_logical = logical
        gsub(/[^A-Za-z0-9_]/, "_", safe_logical)
        base = safe_db "_" safe_logical

        if (type == "L") {
            path = log_dir "/" base ".ldf"
        } else if (type == "D") {
            path = data_dir "/" base (data_files++ ? ".ndf" : ".mdf")
        } else {
            path = data_dir "/" base
        }

        gsub(q, q q, logical)
        printf "%s MOVE N%s%s%s TO N%s%s%s", (count++ ? "," : ""), q, logical, q, q, path, q
    }
')"

if [ -z "$moves" ]; then
    echo "Unable to read the backup file list." >&2
    exit 1
fi

# Check the whole backup before touching the database, so an unreadable file never leaves it half restored.
sql -Q "RESTORE VERIFYONLY FROM DISK = N'$backup_file'" >&2 || {
    echo "Error: the file is not a valid SQL Server backup." >&2
    exit 1
}

# OFFLINE WITH ROLLBACK IMMEDIATE closes the connections opened by the application and keeps new ones out until
# RESTORE, which brings the database back online. SINGLE_USER would not: this session runs from "master", so an
# application that reconnects could take the only allowed connection before RESTORE runs.
sql -Q "
    IF DB_ID($WPR_SQL_DB_LITERAL) IS NOT NULL
        ALTER DATABASE $WPR_SQL_DB_IDENT SET OFFLINE WITH ROLLBACK IMMEDIATE;
    RESTORE DATABASE $WPR_SQL_DB_IDENT FROM DISK = N'$backup_file' WITH REPLACE, $moves;
" >&2
status=$?

# A failed restore leaves the previous database offline: bring it back.
if [ "$status" -ne 0 ]; then
    sql -Q "
        IF DATABASEPROPERTYEX($WPR_SQL_DB_LITERAL, 'Status') = 'OFFLINE'
            ALTER DATABASE $WPR_SQL_DB_IDENT SET ONLINE;
    " >&2
fi

exit "$status"
SH

###
## Run one of the scripts above in the database container, after the prelude.
##
## The scripts receive the target database as WPR_SQL_DB_NAME (raw), WPR_SQL_DB_IDENT (bracket-quoted identifier)
## and WPR_SQL_DB_LITERAL (N'' string literal), so they never have to escape the name themselves.
##
## Usage: wpr_db_driver_sqlsrv_sh <script> [args...]
###
wpr_db_driver_sqlsrv_sh() {
    local script="${1:?Provide the script}"
    shift

    wpr_db_service_exec \
        --env "SQLCMDPASSWORD=$WPR_DB__ADMIN_PASSWORD" \
        --env "WPR_SQL_USER=$WPR_DB__ADMIN_USER" \
        --env "WPR_SQL_DB_NAME=$WPR_DB__NAME" \
        --env "WPR_SQL_DB_IDENT=[${WPR_DB__NAME//]/]]}]" \
        --env "WPR_SQL_DB_LITERAL=N'${WPR_DB__NAME//\'/\'\'}'" \
        -- sh -c "$__WPR_DB_SQLSRV_PRELUDE"$'\n'"$script" sh "$@"
}
export -f wpr_db_driver_sqlsrv_sh

wpr_db_driver_sqlsrv_wait_ready() {
    wpr_db_driver_sqlsrv_sh "$__WPR_DB_SQLSRV_WAIT_READY" "${1:-90}"
}
export -f wpr_db_driver_sqlsrv_wait_ready

wpr_db_driver_sqlsrv_export() {
    wpr_db_driver_sqlsrv_sh "$__WPR_DB_SQLSRV_EXPORT"
}
export -f wpr_db_driver_sqlsrv_export

wpr_db_driver_sqlsrv_import() {
    wpr_db_driver_sqlsrv_sh "$__WPR_DB_SQLSRV_IMPORT"
}
export -f wpr_db_driver_sqlsrv_import
