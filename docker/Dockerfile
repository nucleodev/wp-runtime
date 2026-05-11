ARG PHP_VERSION
FROM wordpress:php${PHP_VERSION:?}-fpm

ENV DEBIAN_FRONTEND=noninteractive \
    RUN_IN_CONTAINER=1

# Install additional packages
RUN apt-get update -y \
    && apt-get install -y --no-install-recommends build-essential gosu wget curl git zip unzip rsync vim socat rsyslog less \
                dnsutils iproute2 libpq-dev libsqlite3-dev libssl-dev locales jq \
    && docker-php-ext-install pdo_mysql pdo_pgsql pdo_sqlite ftp \
# Install yq for YAML file manipulation
    && wget https://github.com/mikefarah/yq/releases/latest/download/yq_linux_amd64 -O /usr/local/bin/yq && chmod +x /usr/local/bin/yq \
# Clear the apt cache
    && rm -rf /var/lib/apt/lists/*

# SQL Server and PECL extension installation
ARG INCLUDE_SQLSRV=""
RUN if [ "$INCLUDE_SQLSRV" = "yes" ]; then \
    apt-get update -y \
# Dependências
    && apt-get install -y --no-install-recommends gnupg2 unixodbc-dev \
# Add the official Microsoft SQL Server repository
    && curl https://packages.microsoft.com/keys/microsoft.asc | apt-key add - \
    && curl https://packages.microsoft.com/config/debian/$(. /etc/os-release && echo "$VERSION_ID")/prod.list > /etc/apt/sources.list.d/mssql-release.list \
    && apt-get update -y \
# Install the SQL Server ODBC driver and command-line tools
    && ACCEPT_EULA=Y apt-get install -y --no-install-recommends msodbcsql18 mssql-tools18 \
#    && echo 'export PATH="$PATH:/opt/mssql-tools18/bin"' >> /etc/profile \
# PHP 7.4-compatible version
    && pecl install sqlsrv-5.10.1 pdo_sqlsrv-5.10.1 \
    && docker-php-ext-enable sqlsrv pdo_sqlsrv \
# Clean the cache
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
ENV GTK_IM_MODULE=cedilla QT_IM_MODULE=cedilla \
# Aplica o português nas constantes de idioma
    LANG=pt_BR.UTF-8 LC_ALL=pt_BR.UTF-8 LC_CTYPE=pt_BR.UTF-8 LANGUAGE=pt_BR.UTF-8 \
# Change the server time zone
    TZ=America/Sao_Paulo

ARG NODE_VERSION
# Disable kernel logs in rsyslog
RUN sed -i '/imklog/s/^/#/' /etc/rsyslog.conf \
### NodeJS e NPM
    && curl -sL https://deb.nodesource.com/setup_${NODE_VERSION:?}.x | bash - \
    && apt-get -y install nodejs \
# Some Node.js versions do not install npm
    && if [ -z "$(command -v npm)" ]; then \
        apt-get -y install npm; \
    fi \
    && mkdir -p /.npm && chmod 777 /.npm \
    && mkdir -p /.config && chmod 777 /.config \
    && touch /.npmrc && chmod 777 /.npmrc \
    && mkdir -p /usr/lib/node_modules && chmod 777 /usr/lib/node_modules \
# Avoid "gyp ERR" during installations
    && npm install -g node-gyp \
### Yarn
    && curl -sS https://dl.yarnpkg.com/debian/pubkey.gpg | gpg --dearmor -o /usr/share/keyrings/yarnkey.gpg \
    && echo "deb [signed-by=/usr/share/keyrings/yarnkey.gpg] https://dl.yarnpkg.com/debian/ stable main" | tee /etc/apt/sources.list.d/yarn.list \
    && apt-get -y update \
    && apt-get -y install yarn \
    && mkdir -p /.yarn && chmod 777 /.yarn \
    && mkdir -p /.cache && chmod 777 /.cache \
    && mkdir -p /.cache/yarn && chmod 777 /.cache/yarn \
    && touch /.yarnrc && chmod 777 /.yarnrc \
### Composer
    && curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer \
    && mkdir /.composer && chmod 777 /.composer \
### WP-CLI
    && curl -L https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar -o /usr/local/bin/wp \
    && chmod +x /usr/local/bin/wp \
### Clear the apt cache
    && rm -rf /var/lib/apt/lists/*

# Copy the image files
COPY rootfs /
COPY php/fpm/normal.conf /usr/local/etc/php-fpm.d/www.conf
COPY php/custom.ini /usr/local/etc/php/conf.d/custom.ini

ARG BUILDER_VERSION
RUN chmod +x /usr/local/bin/legacy-runtime-entrypoint.sh \
    && echo "${BUILDER_VERSION:?}" > /opt/legacy-runtime-builder-version.txt \
# Initialize the working directory
    && mkdir -p /var/www/html \
    && chown -R www-data:www-data /var/www

#VOLUME ["/var/www/html"]
ENTRYPOINT ["/bin/bash", "/usr/local/bin/legacy-runtime-entrypoint.sh"]
CMD ["php-fpm"]
WORKDIR /var/www/html
