# syntax=docker/dockerfile:1
ARG PHP_VERSION
FROM wordpress:php${PHP_VERSION:?}-fpm

ENV DEBIAN_FRONTEND=noninteractive \
    RUN_IN_CONTAINER=1

# Install additional packages
RUN apt-get update -y \
    && apt-get install -y --no-install-recommends \
        build-essential \
        gosu \
        wget \
        curl \
        git \
        zip \
        unzip \
        rsync \
        vim-tiny \
        socat \
        less \
        dnsutils \
        iproute2 \
        libpq-dev \
        libsqlite3-dev \
        libssl-dev \
        locales \
        jq \
    && docker-php-ext-install pdo_mysql pdo_pgsql pdo_sqlite ftp \
# vim-tiny only provides the vi command
    && ln -s vim.tiny /usr/bin/vim \
# Install yq for YAML file manipulation
    && case "$(dpkg --print-architecture)" in \
        armel | armhf) yq_arch=arm ;; \
        i386) yq_arch=386 ;; \
        ppc64el) yq_arch=ppc64le ;; \
        *) yq_arch="$(dpkg --print-architecture)" ;; \
    esac \
    && wget "https://github.com/mikefarah/yq/releases/latest/download/yq_linux_${yq_arch}" -O /usr/local/bin/yq \
    && chmod +x /usr/local/bin/yq \
# Clear the apt cache
    && rm -rf /var/lib/apt/lists/*

# SQL Server and PECL extension installation
ARG INCLUDE_SQLSRV=""
RUN if [ "$INCLUDE_SQLSRV" = "yes" ]; then \
# 5.13.x requires PHP 8.3+; 5.10.1 is the last release that supports PHP 7.4 and also builds on PHP 8.2
        SQLSRV_VERSION="$(php -r 'echo PHP_VERSION_ID >= 80300 ? "5.13.3" : "5.10.1";')" \
        && apt-get update -y \
# Install dependencies
        && apt-get install -y --no-install-recommends unixodbc-dev $PHPIZE_DEPS \
# Add the official Microsoft repository and its signing key (apt-key no longer exists in Debian 13)
        && curl -fsSL -o /tmp/packages-microsoft-prod.deb "https://packages.microsoft.com/config/debian/$(. /etc/os-release && echo "$VERSION_ID")/packages-microsoft-prod.deb" \
        && dpkg -i /tmp/packages-microsoft-prod.deb \
        && rm /tmp/packages-microsoft-prod.deb \
        && apt-get update -y \
# Install the SQL Server ODBC driver and command-line tools
        && ACCEPT_EULA=Y apt-get install -y --no-install-recommends msodbcsql18 mssql-tools18 \
        && pecl install "sqlsrv-$SQLSRV_VERSION" "pdo_sqlsrv-$SQLSRV_VERSION" \
        && docker-php-ext-enable sqlsrv pdo_sqlsrv \
# Clear the apt cache
        && rm -rf /var/lib/apt/lists/* ; \
    fi

# Generate the default locale and other common ones. The entrypoint generates any other locale set in LANG whenever a
# container starts, which delays every command.
RUN for locale in \
        de_DE en_GB en_US es_ES fr_FR it_IT ja_JP ko_KR \
        nl_NL pl_PL pt_BR pt_PT ru_RU tr_TR zh_CN zh_TW; \
    do \
        localedef -i "$locale" -f UTF-8 "$locale.UTF-8" || exit 1; \
    done

# Defaults of runtime.locale and runtime.timezone, which wpr passes to the container
ENV LANG=en_US.UTF-8 \
    TZ=UTC

# Create a directory for user files used by the runtime
RUN mkdir -p /home/wp-runtime \
    && chown -R www-data:www-data /home/wp-runtime \
# Create shared cache and temporary configuration directories
    && install -d -o www-data -g www-data -m 0755 \
        /home/wp-runtime/.npm \
        /home/wp-runtime/.npm-global \
        /home/wp-runtime/.cache \
        /home/wp-runtime/.cache/node \
        /home/wp-runtime/.cache/node/corepack \
        /home/wp-runtime/.cache/node/corepack/v1 \
        /home/wp-runtime/.composer \
        /home/wp-runtime/.composer/cache \
        /home/wp-runtime/.yarn \
        /home/wp-runtime/.yarn/berry \
        /home/wp-runtime/.config

ENV HOME=/home/wp-runtime \
    XDG_CONFIG_HOME=/home/wp-runtime/.config \
    XDG_CACHE_HOME=/home/wp-runtime/.cache \
    YARN_ENABLE_GLOBAL_CACHE=true \
    NPM_CONFIG_PREFIX=/home/wp-runtime/.npm-global \
    COREPACK_HOME=/home/wp-runtime/.cache/node/corepack \
    COREPACK_ENABLE_DOWNLOAD_PROMPT=0 \
    PATH="/home/wp-runtime/.composer/vendor/bin:/home/wp-runtime/.npm-global/bin:${PATH}"

ARG NODE_VERSION

# Node.js, NPM and Yarn
RUN apt-get update -y \
    && curl -fsSL -o /tmp/setup-node.sh "https://deb.nodesource.com/setup_${NODE_VERSION:?}.x" \
    && bash /tmp/setup-node.sh \
    && rm /tmp/setup-node.sh \
    && apt-get -y install nodejs \
# Debian also has a nodejs package, so check that the requested version was installed
    && case "$NODE_VERSION" in \
        *[!0-9]*) ;; \
        *) node -v | grep "^v$NODE_VERSION\." || { echo "Node.js $NODE_VERSION was not installed" >&2; exit 1; } ;; \
    esac \
# Some Node.js versions do not install npm
    && if [ -z "$(command -v npm)" ]; then \
        apt-get -y install npm; \
    fi \
# Avoid "gyp ERR" during installations
    && npm install -g node-gyp \
# Yarn Modern via Corepack, which Node.js 25+ does not include. It is installed in /usr/local because the login shells of
# the development services reset PATH, leaving out the global npm directory of the user.
    && if [ -z "$(command -v corepack)" ]; then \
        npm install -g --prefix /usr/local corepack; \
    fi \
    && corepack enable \
    && corepack prepare yarn@stable --activate \
    && yarn --version \
# Composer
    && curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer \
# WP-CLI
    && curl -L https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar -o /usr/local/bin/wp \
    && chmod +x /usr/local/bin/wp \
# Remove temporary files created during installation as root
    && rm -f /home/wp-runtime/.npmrc \
             /home/wp-runtime/.yarnrc \
             /home/wp-runtime/.yarnrc.yml \
# Remove the npm and compile caches and the Node.js headers. node-gyp downloads its own headers for the active version.
    && rm -rf /home/wp-runtime/.npm/* /tmp/node-compile-cache /usr/include/node \
# Ensure the user directory is owned by www-data to avoid permission issues
    && chown www-data:www-data -R /home/wp-runtime \
## Ensure the global npm directory is owned by www-data to avoid permission issues
#    && chown www-data:www-data -R /usr/lib/node_modules \
# Clear the apt cache
    && rm -rf /var/lib/apt/lists/*

# Copy the image files
COPY rootfs /

ARG BUILD_VERSION
ARG BUILD_DATE

LABEL org.opencontainers.image.title="WP Runtime" \
      org.opencontainers.image.version="$BUILD_VERSION" \
      org.opencontainers.image.created="$BUILD_DATE"

ENV WP_RUNTIME_VERSION="$BUILD_VERSION" \
    WP_RUNTIME_BUILD_DATE="$BUILD_DATE"

RUN chmod +x /usr/local/bin/wp-runtime-entrypoint.sh \
# Save build information
    && mkdir -p /usr/local/share/wp-runtime \
    && printf '%s\n' \
        "WP_RUNTIME_VERSION=\"$BUILD_VERSION\"" \
        "WP_RUNTIME_BUILD_DATE=\"$BUILD_DATE\"" \
        > /usr/local/share/wp-runtime/build-info.env \
# Initialize the working directory
    && mkdir -p /var/www/html \
    && chown -R www-data:www-data /var/www

VOLUME ["/var/www/html"]
ENTRYPOINT ["/bin/bash", "/usr/local/bin/wp-runtime-entrypoint.sh"]
CMD ["php-fpm"]
WORKDIR /var/www/html
