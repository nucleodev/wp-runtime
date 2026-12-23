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

# NodeJS e NPM
RUN apt-get update -y \
    && curl -sL https://deb.nodesource.com/setup_${NODE_VERSION:?}.x | bash - \
    && apt-get -y install nodejs \
# Some Node.js versions do not install npm
    && if [ -z "$(command -v npm)" ]; then \
        apt-get -y install npm; \
    fi \
# Avoid "gyp ERR" during installations
    && npm install -g node-gyp \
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
    && rm -f /home/wp-runtime/.npmrc \
             /home/wp-runtime/.yarnrc \
             /home/wp-runtime/.yarnrc.yml \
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
