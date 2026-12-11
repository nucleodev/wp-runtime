#!/usr/bin/env bash

# Prevent the script from being loaded more than once
[[ -n "${__WPR_LIB_DATABASE_POSTGRES_LOADED:-}" ]] && return 0
__WPR_LIB_DATABASE_POSTGRES_LOADED=1

###
## Database driver for PostgreSQL.
##
## PostgreSQL is not part of the base Compose file: the project provides the service in its own Compose file. The
## connection values are read from that service's environment, following the official "postgres" image variables,
## so no wp-runtime configuration is needed. The client tools ("psql", "pg_dump", "pg_restore", "pg_isready") run
## inside the service container, and the password is passed through PGPASSWORD.
##
## Two native dump formats are supported. "export" writes a "pg_dump" custom-format archive (".dump", the default)
## restored with "pg_restore", or a plain SQL script applied with "psql" when the target file name ends in ".sql".
## "import" detects the format from the dump itself. Archives are fully validated before the database is reset;
## SQL scripts can only be checked to be text.
##
## Driver-specific context (exported by "wpr_db_driver_postgres_load_context"):
##   WPR_DB__ADMIN_USER      User for every operation: POSTGRES_USER, or "postgres" (the image superuser).
##   WPR_DB__ADMIN_PASSWORD  Its password: POSTGRES_PASSWORD.
##
## Without "--service", the "postgres" service is used. Without "--database", the target is POSTGRES_DB, which
## defaults to the user name, as in the official image.
##
## "reset" uses DROP DATABASE ... WITH (FORCE), which requires PostgreSQL 13 or later. It recreates the database with
## its previous owner, encoding, locale, database-level privileges (CONNECT, CREATE, TEMPORARY) and "ALTER
## DATABASE/ROLE ... SET" settings, and "import" creates the restored
## objects as that owner, so the role the application connects with keeps owning them. Grants on tables or other
## objects to roles other than the owner are not restored, since those roles may not exist here.
###

wpr_db_driver_postgres_load_context() {
    local service_env_json

    if [[ -z "$WPR_DB__SERVICE" ]]; then
        WPR_DB__SERVICE="postgres"
    fi

    service_env_json="$(get_wpr_db_service_environment_json)" || return $?

    WPR_DB__ADMIN_USER="$(jq -r '.POSTGRES_USER // "postgres" | select(. != "") // "postgres"' <<<"$service_env_json")"
    WPR_DB__ADMIN_PASSWORD="$(jq -r '.POSTGRES_PASSWORD // ""' <<<"$service_env_json")"
    WPR_DB__DUMP_EXTENSION="dump"

    if [[ -z "$WPR_DB__NAME" ]]; then
        WPR_DB__NAME="$(jq -r --arg user "$WPR_DB__ADMIN_USER" \
            '.POSTGRES_DB // $user | select(. != "") // $user' <<<"$service_env_json")"
    fi

    export WPR_DB__SERVICE WPR_DB__NAME WPR_DB__ADMIN_USER WPR_DB__ADMIN_PASSWORD WPR_DB__DUMP_EXTENSION
}
export -f wpr_db_driver_postgres_load_context

###
## Run a PostgreSQL client tool in the database container as the administrative user.
##
## Usage: wpr_db_driver_postgres_run <tool> [args...]
###
wpr_db_driver_postgres_run() {
    local tool="${1:?Informe a ferramenta}"
    shift

    wpr_db_service_exec --env "PGPASSWORD=$WPR_DB__ADMIN_PASSWORD" -- \
        "$tool" --username="$WPR_DB__ADMIN_USER" "$@"
}
export -f wpr_db_driver_postgres_run

###
## Quote an identifier for use in SQL statements.
###
wpr_db_driver_postgres_quote_identifier() {
    local identifier="${1:-}"

    printf '"%s"' "${identifier//\"/\"\"}"
}
export -f wpr_db_driver_postgres_quote_identifier

###
## Quote a string literal for use in SQL statements.
###
wpr_db_driver_postgres_quote_literal() {
    local value="${1:-}"

    printf "'%s'" "${value//\'/\'\'}"
}
export -f wpr_db_driver_postgres_quote_literal

###
## Run a query and print its rows unaligned, one per line, without headers.
##
## Usage: wpr_db_driver_postgres_query <database> <sql>
###
wpr_db_driver_postgres_query() {
    local database="${1:?Informe o banco de dados}"
    local sql="${2:?Informe a consulta}"

    wpr_db_driver_postgres_run psql \
        --no-psqlrc \
        --quiet \
        --set=ON_ERROR_STOP=1 \
        --tuples-only \
        --no-align \
        --dbname="$database" \
        --command="$sql" </dev/null
}
export -f wpr_db_driver_postgres_query

###
## Print the owner of "$WPR_DB__NAME", or nothing when the database does not exist.
###
wpr_db_driver_postgres_database_owner() {
    local maintenance_database="${1:-postgres}"

    wpr_db_driver_postgres_query "$maintenance_database" "
        SELECT pg_catalog.pg_get_userbyid(datdba)
        FROM pg_catalog.pg_database
        WHERE datname = $(wpr_db_driver_postgres_quote_literal "$WPR_DB__NAME")
    "
}
export -f wpr_db_driver_postgres_database_owner

###
## Wait until the server accepts connections.
##
## The check goes over TCP on purpose: on its first start, the image entrypoint runs a temporary server that only
## listens on the Unix socket, initializes the database and restarts it. Only the final server listens on TCP.
###
wpr_db_driver_postgres_wait_ready() {
    local timeout="${1:-60}"

    # shellcheck disable=SC2016 # Expanded by the container shell
    wpr_db_service_exec --env "PGPASSWORD=$WPR_DB__ADMIN_PASSWORD" -- sh -c '
        elapsed=0
        until pg_isready --quiet --host=127.0.0.1 --username="$1" --dbname=postgres; do
            if [ "$elapsed" -ge "$2" ]; then
                echo "O servidor de banco de dados não ficou disponível em $2 segundos." >&2
                exit 1
            fi
            [ "$elapsed" -eq 0 ] && echo "Aguardando o servidor de banco de dados ficar disponível..." >&2
            sleep 1
            elapsed=$((elapsed + 1))
        done
    ' sh "$WPR_DB__ADMIN_USER" "$timeout"
}
export -f wpr_db_driver_postgres_wait_ready

###
## Print the dump format for the "db:export" target: "plain" when the file name ends in ".sql" (before any
## compression extension), "custom" otherwise, including stdout.
###
wpr_db_driver_postgres_export_format() {
    local name="${WPR_DB__DUMP_FILE:-}"

    name="${name,,}"
    name="${name%.gz}"
    name="${name%.zst}"

    if [[ "$name" == *.sql ]]; then
        echo "plain"
    else
        echo "custom"
    fi
}
export -f wpr_db_driver_postgres_export_format

###
## Write a dump to stdout, in the format chosen by "wpr_db_driver_postgres_export_format":
##
##   custom  "pg_dump" archive, restored with "pg_restore". It keeps ownership and privileges; "import" decides what
##           to restore. It is first written to a file in the container, because an archive written to a pipe has
##           no data offsets, which "pg_restore" needs to restore entries out of archive order (as "import" does).
##   plain   SQL script, applied with "psql". It has no ownership or grants, so it can be applied by any user, and
##           "--clean --if-exists" drops each object first, for imports made without "reset".
###
wpr_db_driver_postgres_export() {
    local format

    format="$(wpr_db_driver_postgres_export_format)"

    if [[ "$format" == "plain" ]]; then
        wpr_db_driver_postgres_run pg_dump \
            --format=plain \
            --no-owner \
            --no-privileges \
            --clean \
            --if-exists \
            --dbname="$WPR_DB__NAME"
        return
    fi

    # shellcheck disable=SC2016 # Expanded by the container shell
    wpr_db_service_exec --env "PGPASSWORD=$WPR_DB__ADMIN_PASSWORD" -- sh -c '
        work_dir="$(mktemp -d /tmp/wpr-db.XXXXXX)" || exit 1
        trap "rm -rf \"$work_dir\"" EXIT

        pg_dump --username="$1" --dbname="$2" --format=custom --file="$work_dir/dump" || exit 1
        cat "$work_dir/dump"
    ' sh "$WPR_DB__ADMIN_USER" "$WPR_DB__NAME"
}
export -f wpr_db_driver_postgres_export

###
## Check, before anything is changed, that the dump read from stdin can be imported. A "pg_dump" archive (it starts
## with "PGDMP") is checked with "pg_restore --list", which only reads its header and table of contents. Anything
## else is treated as a SQL script, which "psql" cannot validate without running, so it must only look like text and
## must not switch database.
###
# Runs in a subshell, so the EXIT trap only removes the sample file.
wpr_db_driver_postgres_validate() (
    local sample

    sample="$(mktemp)"
    # shellcheck disable=SC2064 # Expand the path now
    trap "rm -f '$sample'" EXIT
    head -c 65536 >"$sample"

    if [[ "$(head -c 5 "$sample")" == "PGDMP" ]]; then
        # "pg_restore --list" stops reading after the table of contents, so the writer may get SIGPIPE: only the
        # reader's status matters (pipefail is turned off for this subshell only).
        set +o pipefail
        { cat "$sample" && cat; } 2>/dev/null | wpr_db_driver_postgres_run pg_restore --list >/dev/null
        return
    fi

    requires_wpr_db_dump_sample_text "$sample" || return 1
    requires_wpr_db_dump_not_from "$sample" '^-- (MySQL|MariaDB) dump' "MariaDB/MySQL" "mariadb" || return 1

    # "pg_dump --create" and pg_dumpall write "\connect <name>" after each CREATE DATABASE. Only that line is
    # matched: COPY data writes a backslash as "\\", so rows never match it, while a row may hold any other text.
    requires_wpr_db_dump_single_database "$sample" '^\\connect ' \
        "Gere o dump sem --create (ou com pg_dump em vez de pg_dumpall)."
)
export -f wpr_db_driver_postgres_validate

###
## Give every object the administrative user created in the current database to the role in "target". Used after
## a SQL script runs as the administrative user, in the same transaction. "__WPR_TARGET_LITERAL__" is replaced with
## the role name as a string literal. Extension members are skipped, as they
## belong to their extension, and so are sequences owned by a column, which follow their table.
###
read -r -d '' __WPR_DB_POSTGRES_TRANSFER_OWNERSHIP <<'SQL' || true
DO $wpr$
DECLARE
    target text := __WPR_TARGET_LITERAL__;
    me oid := (SELECT oid FROM pg_catalog.pg_roles WHERE rolname = current_user);
    item record;
BEGIN
    FOR item IN
        WITH user_namespaces AS (
            SELECT oid, nspname, nspowner FROM pg_catalog.pg_namespace
            WHERE nspname NOT IN ('pg_catalog', 'information_schema') AND nspname NOT LIKE 'pg\_%'
        ),
        extension_members AS (
            SELECT classid, objid FROM pg_catalog.pg_depend WHERE deptype = 'e'
        )
        SELECT format('ALTER SCHEMA %I OWNER TO %I', n.nspname, target) AS statement
        FROM user_namespaces n
        WHERE n.nspowner = me
            AND (n.oid, 'pg_catalog.pg_namespace'::regclass) NOT IN (SELECT objid, classid FROM extension_members)
        UNION ALL
        SELECT format('ALTER %s %I.%I OWNER TO %I',
            CASE c.relkind
                WHEN 'v' THEN 'VIEW'
                WHEN 'm' THEN 'MATERIALIZED VIEW'
                WHEN 'S' THEN 'SEQUENCE'
                WHEN 'f' THEN 'FOREIGN TABLE'
                ELSE 'TABLE'
            END,
            n.nspname, c.relname, target)
        FROM pg_catalog.pg_class c
        JOIN user_namespaces n ON n.oid = c.relnamespace
        WHERE c.relowner = me
            AND c.relkind IN ('r', 'p', 'v', 'm', 'S', 'f')
            AND (c.oid, 'pg_catalog.pg_class'::regclass) NOT IN (SELECT objid, classid FROM extension_members)
            AND NOT (c.relkind = 'S' AND EXISTS (
                SELECT 1 FROM pg_catalog.pg_depend d
                WHERE d.classid = 'pg_catalog.pg_class'::regclass AND d.objid = c.oid AND d.deptype IN ('a', 'i')
            ))
        UNION ALL
        SELECT format('ALTER %s %s OWNER TO %I',
            CASE p.prokind WHEN 'a' THEN 'AGGREGATE' ELSE 'ROUTINE' END, p.oid::regprocedure, target)
        FROM pg_catalog.pg_proc p
        JOIN user_namespaces n ON n.oid = p.pronamespace
        WHERE p.proowner = me
            AND (p.oid, 'pg_catalog.pg_proc'::regclass) NOT IN (SELECT objid, classid FROM extension_members)
        UNION ALL
        SELECT format('ALTER %s %s OWNER TO %I',
            CASE t.typtype WHEN 'd' THEN 'DOMAIN' ELSE 'TYPE' END, t.oid::regtype, target)
        FROM pg_catalog.pg_type t
        JOIN user_namespaces n ON n.oid = t.typnamespace
        WHERE t.typowner = me
            AND (t.typtype IN ('e', 'd', 'r')
                OR (t.typtype = 'c' AND (SELECT relkind FROM pg_catalog.pg_class WHERE oid = t.typrelid) = 'c'))
            AND (t.oid, 'pg_catalog.pg_type'::regclass) NOT IN (SELECT objid, classid FROM extension_members)
    LOOP
        EXECUTE item.statement;
    END LOOP;
END
$wpr$;
SQL

###
## Restore a dump read from stdin, in either format "export" writes (detected from its first bytes).
##
## The restored objects end up owned by the database owner, so the role the application connects with keeps
## owning them, while extensions, which mostly require a superuser, are created by the administrative user. Each
## pass runs in a single transaction and stops on the first error.
##
##   custom  "pg_restore --no-owner --no-privileges", since the source roles may not exist here, in two passes:
##           extensions as the administrative user, then the rest as the owner ("--role"). "--clean --if-exists"
##           drops the objects the archive contains first, for imports made without "reset".
##   plain   "psql" runs the script as the administrative user, then gives the owner every object it created, in the
##           same transaction. Ownership statements in the script are applied as written, so their roles must exist.
###
wpr_db_driver_postgres_import() {
    local owner
    local role=""
    local owner_literal
    local transfer_sql=""

    owner="$(wpr_db_driver_postgres_database_owner)" || return $?
    if [[ -n "$owner" && "$owner" != "$WPR_DB__ADMIN_USER" ]]; then
        role="$owner"
        owner_literal="$(wpr_db_driver_postgres_quote_literal "$owner")"
        # The quoted replacement keeps "&" literal (bash "patsub_replacement").
        transfer_sql="${__WPR_DB_POSTGRES_TRANSFER_OWNERSHIP//__WPR_TARGET_LITERAL__/"$owner_literal"}"
    fi

    # shellcheck disable=SC2016 # Expanded by the container shell
    wpr_db_service_exec \
        --env "PGPASSWORD=$WPR_DB__ADMIN_PASSWORD" \
        --env "WPR_PG_USER=$WPR_DB__ADMIN_USER" \
        --env "WPR_PG_DB=$WPR_DB__NAME" \
        --env "WPR_PG_ROLE=$role" \
        --env "WPR_PG_TRANSFER_SQL=$transfer_sql" \
        -- sh -c '
        work_dir="$(mktemp -d /tmp/wpr-db.XXXXXX)" || exit 1
        trap "rm -rf \"$work_dir\"" EXIT
        dump="$work_dir/dump"

        cat >"$dump" || exit 1

        if [ "$(head -c 5 "$dump")" != "PGDMP" ]; then
            # "--single-transaction" wraps every "--file" in one transaction. Query results printed by the script
            # (e.g. set_config) are discarded.
            printf "%s\n" "$WPR_PG_TRANSFER_SQL" >"$work_dir/transfer.sql"
            exec psql --username="$WPR_PG_USER" --dbname="$WPR_PG_DB" --no-psqlrc --quiet \
                --set=ON_ERROR_STOP=1 --single-transaction --output=/dev/null \
                --file="$dump" --file="$work_dir/transfer.sql"
        fi

        restore() {
            pg_restore --username="$WPR_PG_USER" --dbname="$WPR_PG_DB" --no-owner --no-privileges \
                --single-transaction --exit-on-error "$@" "$dump"
        }

        if [ -z "$WPR_PG_ROLE" ]; then
            restore --clean --if-exists
            exit $?
        fi

        # Split the table of contents: extensions and their comments go to the first pass, the rest to the second.
        # Entries look like "215; 3079 16385 EXTENSION - postgis" and "4189; 0 0 COMMENT - EXTENSION postgis".
        pg_restore --list "$dump" >"$work_dir/toc" || exit 1
        awk "
            /^;/ { next }
            \$4 == \"EXTENSION\" || (\$4 == \"COMMENT\" && \$6 == \"EXTENSION\") { print }
        " "$work_dir/toc" >"$work_dir/extensions.list"

        if [ -s "$work_dir/extensions.list" ]; then
            # Extensions installed in a schema the archive creates ("WITH SCHEMA <name>") need that schema first:
            # move those SCHEMA entries (and their comments) to the first pass too. Schema entries look like
            # "5; 2615 16390 SCHEMA - extensions postgres".
            pg_restore --use-list="$work_dir/extensions.list" --file=- "$dump" \
                | sed -n "s/^CREATE EXTENSION .* WITH SCHEMA \(.*\);\$/\1/p" \
                | sed "s/^\"\(.*\)\"\$/\1/; s/\"\"/\"/g" >"$work_dir/extension_schemas" || exit 1

            # Schemas that already exist (imports without "reset") are kept as they are: dropping them would also
            # drop the extension and what depends on it. The others are created in the first pass.
            psql_admin() {
                psql --username="$WPR_PG_USER" --dbname="$WPR_PG_DB" --no-psqlrc --quiet --set=ON_ERROR_STOP=1 "$@"
            }
            : >"$work_dir/new_schemas"
            while IFS= read -r schema; do
                exists="$(printf "SELECT 1 FROM pg_catalog.pg_namespace WHERE nspname = :\047schema\047;\n" \
                    | psql_admin --tuples-only --no-align --set=schema="$schema")" || exit 1
                [ -n "$exists" ] || printf "%s\n" "$schema" >>"$work_dir/new_schemas"
            done <"$work_dir/extension_schemas"

            awk -v schemas="$work_dir/extension_schemas" -v new_schemas="$work_dir/new_schemas" \
                -v first="$work_dir/first.list" -v objects="$work_dir/objects.list" "
                BEGIN {
                    while ((getline name < schemas) > 0) wanted[name] = 1
                    while ((getline name < new_schemas) > 0) missing[name] = 1
                }
                /^;/ { next }
                \$4 == \"EXTENSION\" || (\$4 == \"COMMENT\" && \$6 == \"EXTENSION\") { print > first; next }
                \$4 == \"SCHEMA\" && (\$6 in wanted) { if (\$6 in missing) print > first; next }
                \$4 == \"COMMENT\" && \$6 == \"SCHEMA\" && (\$7 in wanted) { if (\$7 in missing) print > first; next }
                { print > objects }
            " "$work_dir/toc"

            # pg_dump writes "CREATE EXTENSION IF NOT EXISTS", so this pass needs no "--clean".
            restore --use-list="$work_dir/first.list" || exit 1

            # The new schemas were created by the administrative user: give them to the owner, like everything else.
            while IFS= read -r schema; do
                printf "ALTER SCHEMA :\"schema\" OWNER TO :\"role\";\n" \
                    | psql_admin --set=schema="$schema" --set=role="$WPR_PG_ROLE" || exit 1
            done <"$work_dir/new_schemas"
        else
            awk "/^;/ { next } { print }" "$work_dir/toc" >"$work_dir/objects.list"
        fi

        if [ -s "$work_dir/objects.list" ]; then
            restore --use-list="$work_dir/objects.list" --clean --if-exists --role="$WPR_PG_ROLE" || exit 1
        fi
    '
}
export -f wpr_db_driver_postgres_import

###
## Print, one per line, the statements that recreate the database named by the "__WPR_DB_LITERAL__" placeholder as
## it is now, after DROP DATABASE: CREATE DATABASE with its owner, encoding and locale (from "template0", the only
## template that accepts any of them), its database-level privileges, and its "ALTER DATABASE/ROLE ... SET"
## settings. Prints nothing when the database does not exist.
##
## Columns that depend on the server version (locale provider, ICU locale and rules) are read through "to_jsonb",
## so the query runs on any supported version. List settings such as search_path are written unquoted, as stored,
## like pg_dumpall does, since quoting them would turn the list into a single element.
###
read -r -d '' __WPR_DB_POSTGRES_RECREATE_STATEMENTS <<'SQL' || true
WITH target AS (
    SELECT d.*, pg_catalog.to_jsonb(d) AS properties
    FROM pg_catalog.pg_database d
    WHERE d.datname = __WPR_DB_LITERAL__
)
SELECT statement FROM (
    SELECT 0 AS position, 0 AS item,
        pg_catalog.format(
            'CREATE DATABASE %I OWNER %I TEMPLATE template0 ENCODING %L LC_COLLATE %L LC_CTYPE %L',
            t.datname, pg_catalog.pg_get_userbyid(t.datdba), pg_catalog.pg_encoding_to_char(t.encoding),
            t.datcollate, t.datctype
        )
        || CASE t.properties->>'datlocprovider'
            WHEN 'i' THEN pg_catalog.format(' LOCALE_PROVIDER icu ICU_LOCALE %L',
                    COALESCE(t.properties->>'datlocale', t.properties->>'daticulocale'))
                || CASE WHEN t.properties->>'daticurules' IS NOT NULL
                    THEN pg_catalog.format(' ICU_RULES %L', t.properties->>'daticurules') ELSE '' END
            WHEN 'b' THEN pg_catalog.format(' LOCALE_PROVIDER builtin BUILTIN_LOCALE %L', t.properties->>'datlocale')
            ELSE ''
        END AS statement
    FROM target t
    UNION ALL
    SELECT 1, 0, pg_catalog.format('REVOKE ALL ON DATABASE %I FROM PUBLIC', t.datname)
    FROM target t
    WHERE t.datacl IS NOT NULL
    UNION ALL
    SELECT 2, 0, pg_catalog.format(
        'GRANT %s ON DATABASE %I TO %s%s',
        a.privilege_type,
        t.datname,
        CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE pg_catalog.quote_ident(pg_catalog.pg_get_userbyid(a.grantee)) END,
        CASE WHEN a.is_grantable THEN ' WITH GRANT OPTION' ELSE '' END
    )
    FROM target t, pg_catalog.aclexplode(t.datacl) a
    UNION ALL
    SELECT 3, c.item,
        CASE WHEN s.setrole = 0
            THEN pg_catalog.format('ALTER DATABASE %I SET ', t.datname)
            ELSE pg_catalog.format('ALTER ROLE %I IN DATABASE %I SET ',
                pg_catalog.pg_get_userbyid(s.setrole), t.datname)
        END
        || pg_catalog.split_part(c.setting, '=', 1) || ' TO '
        || CASE
            WHEN pg_catalog.split_part(c.setting, '=', 1) IN ('search_path', 'temp_tablespaces',
                'session_preload_libraries', 'shared_preload_libraries', 'local_preload_libraries',
                'unix_socket_directories')
            THEN pg_catalog.substr(c.setting, pg_catalog.strpos(c.setting, '=') + 1)
            ELSE pg_catalog.quote_literal(pg_catalog.substr(c.setting, pg_catalog.strpos(c.setting, '=') + 1))
        END
    FROM target t
    JOIN pg_catalog.pg_db_role_setting s ON s.setdatabase = t.oid
    CROSS JOIN LATERAL pg_catalog.unnest(s.setconfig) WITH ORDINALITY AS c(setting, item)
) statements
ORDER BY position, item
SQL

###
## Drop and recreate the database, keeping its owner, encoding, locale, database-level privileges and settings.
###
wpr_db_driver_postgres_reset() {
    local database
    local maintenance_database="postgres"
    local recreate_sql
    local recreate
    local -a recreate_statements=()
    local -a psql_commands=()
    local statement

    database="$(wpr_db_driver_postgres_quote_identifier "$WPR_DB__NAME")"

    # A database cannot be dropped while connected to it.
    if [[ "$WPR_DB__NAME" == "postgres" ]]; then
        maintenance_database="template1"
    fi

    # Capture what DROP DATABASE discards, to recreate it. The quoted replacement keeps "&" literal.
    recreate_sql="${__WPR_DB_POSTGRES_RECREATE_STATEMENTS//__WPR_DB_LITERAL__/"$(
        wpr_db_driver_postgres_quote_literal "$WPR_DB__NAME"
    )"}"
    recreate="$(wpr_db_driver_postgres_query "$maintenance_database" "$recreate_sql")" || return $?
    if [[ -n "$recreate" ]]; then
        mapfile -t recreate_statements <<<"$recreate"
    else
        # The database does not exist yet: create it with the server defaults.
        recreate_statements=("CREATE DATABASE $database")
    fi

    # Each "--command" runs in its own transaction, as DROP/CREATE DATABASE require.
    # "WITH (FORCE)" closes the connections opened by the application.
    psql_commands+=(--command="DROP DATABASE IF EXISTS $database WITH (FORCE)")
    for statement in "${recreate_statements[@]}"; do
        psql_commands+=(--command="$statement")
    done

    wpr_db_driver_postgres_run psql \
        --no-psqlrc \
        --quiet \
        --set=ON_ERROR_STOP=1 \
        --dbname="$maintenance_database" \
        "${psql_commands[@]}"
}
export -f wpr_db_driver_postgres_reset
