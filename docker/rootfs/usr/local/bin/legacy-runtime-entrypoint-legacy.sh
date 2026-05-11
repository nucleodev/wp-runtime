#!/usr/bin/env bash

set -e

# Treat the working directory as the project root
PROJECT_ROOT="$(pwd)"

# Check whether a script exists in package.json or composer.json
check_script() {
    local script_name="$1"
    local package_path="$2"

    if [[ -z "$script_name" ]]; then
        echo "Informe o nome do script." >&2
        return
    elif [[ -z "$package_path" ]]; then
        echo "Informe o caminho de um package.json ou composer.json" >&2
        return
    elif [[ ! "$(basename -- "$package_path")" =~ ^(package.json|composer.json|composer-dev.json)$ ]]; then
        echo "O arquivo deve ser um package.json ou composer.json" >&2
        return
    fi

    # Return one if the script is found in the file
    if [[ -e "$package_path" && -n "$(sed -En "/^\ +\"scripts\"\ *:\ *\{\ */,/^\ +\}/ s/^\ +\"(${script_name})\"\ *:.+/\1/p" "$package_path")" ]]; then
        echo 1
    fi
}

# Development services
dev_services() {
    local nw_cli_version check_version

    echo "== Iniciando serviços de desenvolvimento"

    # Minimum example CLI version
    local min_nw_cli_version="1.1.10"

    # Try to get the example CLI version
    nw_cli_version="$(cd "$PROJECT_ROOT" && composer -q nw version 2>/dev/null | sed -En "s|^v(.+)$|\1|p")"
    if [[ -z "$nw_cli_version" ]]; then
        echo "EXAMPLE-CLI não encontrado." >&2
        echo "É necessário o EXAMPLE-CLI versão $min_nw_cli_version ou superior para executar em modo desenvolvimento." >&2
        exit 1
    fi

    check_version="$(php -r 'echo version_compare("'$nw_cli_version'", "'$min_nw_cli_version'", ">=") ? "1" : "";')"
    if [[ "$check_version" != "1" ]]; then
        echo "A versão $nw_cli_version do EXAMPLE-CLI não é compatível." >&2
        echo "É necessário o EXAMPLE-CLI versão $min_nw_cli_version ou superior para executar em modo desenvolvimento." >&2
        exit 1
    fi

    # Forward internal WordPress requests to the NGINX container
    if [[ -n "$(command -v socat)" && -n "$WEBSERVER_NAME" ]]; then
        if [[ -n "$SERVER_PORT" ]]; then
            socat TCP-LISTEN:${SERVER_PORT},fork,reuseaddr TCP:${WEBSERVER_NAME}:${SERVER_PORT} &
        fi

        if [[ -n "$SERVER_PORT_SSL" ]]; then
            socat TCP-LISTEN:${SERVER_PORT_SSL},fork,reuseaddr TCP:${WEBSERVER_NAME}:${SERVER_PORT_SSL} &
        fi
    fi

    # Run yarn link in all NPM repositories
    mapfile -t npm_repos < <(cd "$PROJECT_ROOT" && composer -q nw list npm 2>/dev/null)
    for npm_repo_name in "${npm_repos[@]}"; do
        npm_repo_path="$PROJECT_ROOT/packages/$npm_repo_name"
        if [[ -e "$npm_repo_path/package.json" ]]; then
            echo "-- NPM Repository $npm_repo_name - yarn link"
            cd "$npm_repo_path" && yarn link
        fi
    done

    # Build all discovered NPM repositories with js-build enabled in nw-config.php
    mapfile -t npm_repos < <(cd "$PROJECT_ROOT" && composer -q nw list npm check-js-build 2>/dev/null)
    for npm_repo_name in "${npm_repos[@]}"; do
        npm_repo_path="$PROJECT_ROOT/packages/$npm_repo_name"
        if [[ -n "$(check_script "watch" "$npm_repo_path/package.json")" ]]; then
            echo "-- NPM Repository $npm_repo_name - yarn watch"
            cd "$npm_repo_path" && yarn watch &
        elif [[ -n "$(check_script "start" "$npm_repo_path/package.json")" ]]; then
            echo "-- NPM Repository $npm_repo_name - yarn start"
            cd "$npm_repo_path" && yarn start &
        fi
    done

    # Start the general project package in watch mode (deprecated)
    if [[ -n "$(check_script "watch" "$PROJECT_ROOT/package.json")" ]]; then
        echo "-- Project Root - yarn watch"
        cd "$PROJECT_ROOT" && yarn watch &
    fi

    # Build all discovered plugins with js-build enabled in nw-config.php
    mapfile -t plugins < <(cd "$PROJECT_ROOT" && composer -q nw list plugins check-js-build 2>/dev/null)
    for plugin_name in "${plugins[@]}"; do
        plugin_path="$PROJECT_ROOT/html/wp-content/plugins/$plugin_name"
        if [[ -n "$(check_script "watch" "$plugin_path/package.json")" ]]; then
            echo "-- Plugin $plugin_name - yarn watch"
            cd "$plugin_path" && yarn watch &
        elif [[ -n "$(check_script "start" "$plugin_path/package.json")" ]]; then
            echo "-- Plugin $plugin_name - yarn start"
            cd "$plugin_path" && yarn start &
        fi
    done

    # Build all discovered themes with js-build enabled in nw-config.php
    mapfile -t themes < <(cd "$PROJECT_ROOT" && composer -q nw list themes check-js-build 2>/dev/null)
    for theme_name in "${themes[@]}"; do
        theme_path="$PROJECT_ROOT/html/wp-content/themes/$theme_name"
        if [[ -n "$(check_script "watch" "$theme_path/package.json")" ]]; then
            echo "-- Theme $theme_name - yarn watch"
            cd "$theme_path" && yarn watch &
        elif [[ -n "$(check_script "start" "$theme_path/package.json")" ]]; then
            echo "-- Theme $theme_name - yarn start"
            cd "$theme_path" && yarn start &
        fi
    done
}

if [[ -n "$GITHUB_TOKEN" ]]; then
    ##
    # NPM
    ##
    # npm authentication for the organization repository on GitHub
    if [[ ! -f /.npmrc ]]; then
        touch /.npmrc
    fi

    # Add the organization as a repository source
    if ! grep -q "@nucleodev:registry=https://npm.pkg.github.com" /.npmrc; then
        echo "@nucleodev:registry=https://npm.pkg.github.com" >>/.npmrc
    fi

    # Add or update the GitHub authentication token
    if ! grep -q "//npm.pkg.github.com/:_authToken=" /.npmrc; then
        echo "//npm.pkg.github.com/:_authToken=${GITHUB_TOKEN}" >>/.npmrc
    else
        sed -Ei "s|(//npm.pkg.github.com/:_authToken=).*|\1${GITHUB_TOKEN}|" /.npmrc
    fi

    ##
    # Composer
    ##
    # Composer authentication for GitHub
    composer --no-interaction config --global github-oauth.github.com "$GITHUB_TOKEN" || true 2>/dev/null
fi

# Start the default execution mode
if [[ -z "$1" || "$1" == 'php-fpm' ]]; then
    # Kill background subprocesses when pressing Ctrl+C
    trap "exit" INT TERM ERR
    trap "kill 0" EXIT

    # Display application versions
    echo "-- Builder Version: $(cat /opt/legacy-runtime-builder-version.txt)"
    #echo "-- PHP Version: $(php -v | grep -Po '(?<=PHP )([0-9.]+)')"
    echo "-- PHP Version: $(php -r 'echo PHP_VERSION;')"
    echo "-- Composer Version: $(composer --version | sed -En "s|.*Composer version ([0-9.]+) .*|\1|pI")"
    echo "-- Node Version: $(node -v | sed 's/^v//')"
    echo "-- Yarn Version: $(yarn -v)"
    echo

    # Hooks for other projects’ custom scripts
    if [[ -d /legacy-runtime-entrypoint.d && -n "$(ls /legacy-runtime-entrypoint.d/before-*.sh 2>/dev/null)" ]]; then
        for script_path in /legacy-runtime-entrypoint.d/before-*.sh; do
            echo "* Carregando script $script_path"
            source "$script_path"
        done
    fi

    if [[ ! -d "$PROJECT_ROOT/html" ]]; then
        echo "Diretório \"public\" não encontrado em \"$PROJECT_ROOT\""
        exit 1
    fi

    # Start the default command in the WordPress container
    cd "$PROJECT_ROOT/html" && bash /usr/local/bin/docker-entrypoint.sh php-fpm &

    # Development services
    dev_services
    #    if [[ "${WP_ENVIRONMENT_TYPE,,}" == "development" || "${DEV_MODE,,}" == "yes" ]]; then
    #        dev_services
    #    fi

    # Hooks for custom scripts
    if [[ -d /legacy-runtime-entrypoint.d && -n "$(ls /legacy-runtime-entrypoint.d/after-*.sh 2>/dev/null)" ]]; then
        for script_path in /legacy-runtime-entrypoint.d/after-*.sh; do
            echo "* Carregando script $script_path"
            source "$script_path"
        done
    fi

    # Make the terminal wait until subprocesses exit
    wait
else
    # CLI command execution
    exec "$@"
fi
