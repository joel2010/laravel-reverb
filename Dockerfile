# ---------- Etapa 1: assets del frontend (Vite + Laravel Echo) ----------
FROM node:22-alpine AS assets
WORKDIR /app
COPY package*.json ./
RUN npm ci
COPY . .
# Vite incrusta las variables VITE_REVERB_* en el build
ARG VITE_REVERB_APP_KEY
ARG VITE_REVERB_HOST
ARG VITE_REVERB_PORT=443
ARG VITE_REVERB_SCHEME=https
ENV VITE_REVERB_APP_KEY=$VITE_REVERB_APP_KEY \
    VITE_REVERB_HOST=$VITE_REVERB_HOST \
    VITE_REVERB_PORT=$VITE_REVERB_PORT \
    VITE_REVERB_SCHEME=$VITE_REVERB_SCHEME
RUN npm run build

# ---------- Etapa 2: dependencias de Composer ----------
FROM composer:2 AS vendor
WORKDIR /app
COPY composer.json composer.lock ./
RUN composer install --no-dev --no-scripts --no-autoloader --prefer-dist --ignore-platform-reqs
COPY . .
RUN composer dump-autoload --optimize --no-dev

# ---------- Etapa 3: imagen PHP (app, reverb y queue) ----------
FROM php:8.3-fpm-bookworm AS php

RUN apt-get update && apt-get install -y --no-install-recommends \
        libzip-dev libicu-dev libonig-dev libuv1-dev unzip git \
    && docker-php-ext-install pdo_mysql mbstring zip intl bcmath pcntl opcache \
    # ext-uv: Reverb la usa automáticamente para soportar más conexiones
    && pecl install uv-beta \
    && docker-php-ext-enable uv \
    && pecl install redis \
    && docker-php-ext-enable redis \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/pear

COPY docker/php/php.ini /usr/local/etc/php/conf.d/zz-app.ini

WORKDIR /var/www/html
COPY --chown=www-data:www-data . .
COPY --chown=www-data:www-data --from=vendor /app/vendor ./vendor
COPY --chown=www-data:www-data --from=assets /app/public/build ./public/build

RUN chmod -R ug+rwX storage bootstrap/cache

USER www-data
# Composer se ejecutó con --no-scripts: registrar aquí los providers (incluido Reverb)
RUN php artisan package:discover --ansi
EXPOSE 9000
CMD ["php-fpm"]

# ---------- Etapa 4: Nginx con los archivos públicos ya compilados ----------
FROM nginx:1.27-alpine AS web
COPY docker/nginx/default.conf /etc/nginx/conf.d/default.conf
COPY --from=php /var/www/html/public /var/www/html/public
