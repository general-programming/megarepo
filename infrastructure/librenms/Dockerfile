# syntax=docker/dockerfile:1

# The upstream image's gosu 1.20 was built with go 1.24.6 and carries 66 known
# Go stdlib / x/sys CVEs. Rebuild it with the current Alpine Go toolchain.
FROM docker.io/library/alpine:3.25 AS gosu-builder
RUN apk add --no-cache go git && \
    git clone --depth 1 https://github.com/tianon/gosu.git /src && \
    cd /src && \
    go get golang.org/x/sys@latest && \
    CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /gosu .

# renovate: datasource=docker depName=librenms/librenms
FROM docker.io/librenms/librenms:26.12.2@sha256:8be9c44610046c425789dd180e062d7962b7686ff106ac67c0e48949129e5760

# Bump all Alpine packages to current 3.25 security releases: php 8.4.29
# (2026-12-17 PHP security release), curl, busybox, krb5, shadow, sqlite.
RUN apk upgrade --no-cache --available

# LibreNMS 26.12.2 (the upstream image still ships 26.12.0), then pull the
# security fixes for its locked composer packages (composer audit clean), then
# reinstall the keycloak socialite plugin on top.
ARG LIBRENMS_VERSION=26.12.2
RUN apk add --no-cache --virtual .build-deps git rsync && \
    git clone --depth 1 --branch ${LIBRENMS_VERSION} https://github.com/librenms/librenms.git /tmp/librenms && \
    rsync -a --delete \
        --exclude=.env --exclude=config.php --exclude=config.d --exclude=storage \
        /tmp/librenms/ /opt/librenms/ && \
    rm -rf /tmp/librenms /opt/librenms/.git /opt/librenms/doc /opt/librenms/tests /opt/librenms/html/plugins/Test && \
    sed -i '/runningUser/d' /opt/librenms/lnms && \
    chown -R librenms:librenms /opt/librenms && \
    su librenms -s /bin/sh -c "cd /opt/librenms && COMPOSER_CACHE_DIR=/tmp composer install --no-dev --no-interaction --no-ansi" && \
    su librenms -s /bin/sh -c "cd /opt/librenms && COMPOSER_CACHE_DIR=/tmp FORCE=1 composer update \
        'symfony/*' guzzlehttp/guzzle laravel/framework phpmailer/phpmailer \
        phpseclib/phpseclib predis/predis spomky-labs/pki-framework web-token/jwt-library \
        --with-dependencies --no-dev --no-interaction --no-ansi" && \
    su librenms -s /bin/sh -c "cd /opt/librenms && php artisan optimize --no-interaction" && \
    su librenms -s /bin/sh -c "cd /opt/librenms && COMPOSER_CACHE_DIR=/tmp php lnms plugin:add socialiteproviders/keycloak" && \
    apk del .build-deps && \
    rm -rf /tmp/* && \
    chown -R nobody:nogroup /opt/librenms

COPY --from=gosu-builder /gosu /usr/local/bin/gosu
