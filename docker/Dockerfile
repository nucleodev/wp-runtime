# syntax=docker/dockerfile:1
ARG PHP_VERSION
FROM wordpress:php${PHP_VERSION:?}-fpm

ENV DEBIAN_FRONTEND=noninteractive \
    RUN_IN_CONTAINER=1 \
    COMPOSER_HOME=/usr/local/share/composer \
    COMPOSER_CACHE_DIR=/tmp/composer-cache \
    NPM_CONFIG_PREFIX=/usr/local/share/npm-global \
    NPM_CONFIG_CACHE=/tmp/npm-cache \
    YARN_CACHE_FOLDER=/tmp/yarn-cache \
    XDG_CONFIG_HOME=/tmp/.config \
    XDG_CACHE_HOME=/tmp/.cache \
    COREPACK_HOME=/tmp/.cache/node/corepack \
    HOME=/tmp \
    PATH="/usr/local/share/composer/vendor/bin:/usr/local/share/npm-global/bin:${PATH}"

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
        vim \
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
# Install yq for YAML file manipulation
    && wget https://github.com/mikefarah/yq/releases/latest/download/yq_linux_amd64 -O /usr/local/bin/yq \
    && chmod +x /usr/local/bin/yq \
# Clear the apt cache
    && rm -rf /var/lib/apt/lists/*

# SQL Server and PECL extension installation
ARG INCLUDE_SQLSRV=""
RUN if [ "$INCLUDE_SQLSRV" = "yes" ]; then \
        apt-get update -y \
# Install dependencies
        && apt-get install -y --no-install-recommends gnupg2 unixodbc-dev \
# Add the official Microsoft SQL Server repository
        && curl https://packages.microsoft.com/keys/microsoft.asc | apt-key add - \
        && curl https://packages.microsoft.com/config/debian/$(. /etc/os-release && echo "$VERSION_ID")/prod.list > /etc/apt/sources.list.d/mssql-release.list \
        && apt-get update -y \
# Install the SQL Server ODBC driver and command-line tools
        && ACCEPT_EULA=Y apt-get install -y --no-install-recommends msodbcsql18 mssql-tools18 \
# PHP 7.4-compatible version
        && pecl install sqlsrv-5.10.1 pdo_sqlsrv-5.10.1 \
        && docker-php-ext-enable sqlsrv pdo_sqlsrv \
# Clear the apt cache
        && rm -rf /var/lib/apt/lists/* ; \
    fi

# Habilita idiomas pt_BR e en_US
RUN sed -ie 's/# en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen \
    && sed -ie 's/# pt_BR.UTF-8 UTF-8/pt_BR.UTF-8 UTF-8/' /etc/locale.gen \
# Aplica o português como idioma principal
    && locale-gen pt_BR.UTF-8 \
    && dpkg-reconfigure locales \
    && update-locale LANG=pt_BR.UTF-8 LANGUAGE=pt_BR.UTF-8 LC_ALL=pt_BR.UTF-8 LC_CTYPE=pt_BR.UTF-8

# Habilita cedilha
ENV GTK_IM_MODULE=cedilla \
    QT_IM_MODULE=cedilla \
# Aplica o português nas constantes de idioma
    LANG=pt_BR.UTF-8 \
    LC_ALL=pt_BR.UTF-8 \
    LC_CTYPE=pt_BR.UTF-8 \
    LANGUAGE=pt_BR.UTF-8 \
# Change the server time zone
    TZ=America/Sao_Paulo

ARG NODE_VERSION

# Create shared cache and temporary configuration directories
RUN install -d -m 1777 \
        /tmp/.config \
        /tmp/.cache \
        /tmp/.cache/node \
        /tmp/.cache/node/corepack \
        /tmp/.cache/node/corepack/v1 \
        /tmp/npm-cache \
        /tmp/yarn-cache \
        /tmp/composer-cache \
# Create global tool directories
    && install -d -m 0755 \
        "$COMPOSER_HOME" \
        "$NPM_CONFIG_PREFIX" \
# NodeJS e NPM
    && curl -sL https://deb.nodesource.com/setup_${NODE_VERSION:?}.x | bash - \
    && apt-get -y install nodejs \
# Some Node.js versions do not install npm
    && if [ -z "$(command -v npm)" ]; then \
        apt-get -y install npm; \
    fi \
# Avoid "gyp ERR" during installations
    && npm install -g node-gyp \
# Allow ordinary users to use the global npm directory without unrestricted write access to the root
    && find "$NPM_CONFIG_PREFIX" -type d -exec chmod 1777 {} + \
    && find "$NPM_CONFIG_PREFIX" -type f -exec chmod a+rX {} + \
# Yarn Modern via Corepack
    && if [ -z "$(command -v corepack)" ]; then \
        npm install -g corepack; \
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
    && rm -f /tmp/.npmrc /tmp/.yarnrc \
# Clear the apt cache
    && rm -rf /var/lib/apt/lists/*

# Copy the image files
COPY rootfs /
COPY php/fpm/normal.conf /usr/local/etc/php-fpm.d/www.conf
COPY php/custom.ini /usr/local/etc/php/conf.d/custom.ini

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
