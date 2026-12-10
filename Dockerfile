ARG PHPVERSION=8.4

# Use an official Python runtime as a parent image
FROM cimg/php:${PHPVERSION}-browsers

# We need an ARG declaration after the FROM so that it can be used below.
ARG PHPVERSION

# Switch to root user
USER root

# Setup apt keys and install google-chrome.
RUN mkdir -p /usr/share/keyrings && \
    curl -fsSL https://dl.google.com/linux/linux_signing_key.pub -o /usr/share/keyrings/google-chrome.asc && \
    echo "deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.asc] https://dl.google.com/linux/chrome/deb/ stable main" > /etc/apt/sources.list.d/google-chrome.list && \
    apt update -y && \
    apt install -y google-chrome-stable

# Install necessary packages for PHP extensions
RUN apt-get update && \
    apt-get install -y \
        dnsutils \
        libmagickwand-dev \
        libzip-dev \
        libsodium-dev \
        libpng-dev \
        libfreetype6-dev \
        zlib1g-dev \
        libicu-dev \
        libxml2-dev \
        g++ \
        git

# Add necessary PHP Extensions
RUN pecl config-set php_ini /usr/local/etc/php/php.ini && \
        pear config-set php_ini /usr/local/etc/php/php.ini && \
        pecl channel-update pecl.php.net

ADD patches/641.diff /tmp/641.diff

RUN apt-get install -y \
    libmagickwand-dev --no-install-recommends \
    && pecl install imagick \
    && docker-php-ext-enable imagick

RUN pecl install pcov
RUN docker-php-ext-enable pcov

RUN pecl install xdebug
RUN docker-php-ext-enable xdebug

# Set the memory limit to unlimited for expensive Composer interactions
RUN echo "memory_limit=-1" > /usr/local/etc/php/conf.d/memory.ini

###########################
# Install build tools things
###########################

# Set the working directory to /build-tools-ci
WORKDIR /build-tools-ci

# Copy the current directory contents into the container at /build-tools-ci
ADD . /build-tools-ci

# Collect the components we need for this image
RUN apt-get update
RUN apt-get install -y ruby jq curl rsync hub
RUN gem install public_suffix -v 5.1.1 && gem install circle-cli

# Make sure we are on the latest version of Composer
RUN composer selfupdate --2

# Add lab in case anyone wants to automate GitLab MR creation, etc.
RUN curl -fsSL -o /tmp/lab.tar.gz https://github.com/zaquestion/lab/releases/download/v0.25.1/lab_0.25.1_linux_amd64.tar.gz && \
    echo "0476a5b5406cdb1c0e224463702225588a2ca74bf236d0b93f7985d304efea91  /tmp/lab.tar.gz" | sha256sum -c - && \
    tar -xzf /tmp/lab.tar.gz -C /usr/local/bin lab && \
    rm /tmp/lab.tar.gz

# Avoid git errors with safe.directory as user root.
RUN git config --global --add safe.directory '*'

# Create an unpriviliged test user
# Group 999 already exists on base image (docker).
RUN useradd -r -m -u 999 -g 999 tester && \
    adduser tester sudo && \
    echo '%sudo ALL=(ALL) NOPASSWD:ALL' >> /etc/sudoers && \
    chown -R tester /usr/local && \
    chown -R tester /build-tools-ci
USER tester

# Avoid git errors with safe.directory as user tester.
RUN git config --global --add safe.directory '*'

# Install terminus
RUN curl -fsSL https://github.com/pantheon-systems/terminus/releases/download/4.1.3/terminus.phar -o /usr/local/bin/terminus && \
    echo "84d0cdc308b4810c85c75d959bc18c71fa1279b371a2e32384ff2d63292d9538  /usr/local/bin/terminus" | sha256sum -c - && \
    chmod +x /usr/local/bin/terminus
RUN terminus self:update

# Install Drush.
# It is recommended that you configure the PATH in your CI to include `vendor/bin` earlier
# than `/usr/local/bin`. This will ensure that the site-local Drush is called first, and
# the old Drush 10 global install (provided here for b/c) is not used.
RUN mkdir -p /usr/local/share/drush
RUN /usr/bin/env composer -n --working-dir=/usr/local/share/drush require drush/drush "^13"
RUN ln -fs /usr/local/share/drush/vendor/drush/drush/drush /usr/local/bin/drush

# Add a collection of useful Terminus plugins
RUN terminus self:plugin:add terminus-build-tools-plugin
RUN terminus self:plugin:add terminus-secrets-manager-plugin
RUN terminus self:plugin:add terminus-secrets-plugin
RUN terminus self:plugin:add terminus-rsync-plugin
RUN terminus self:plugin:add terminus-composer-plugin
RUN terminus self:plugin:add terminus-mass-update
RUN terminus self:plugin:add terminus-site-clone-plugin

ENV TERMINUS_PLUGINS_DIR=/home/tester/.terminus/plugins-4.x
ENV TERMINUS_DEPENDENCIES_BASE_DIR=/home/tester/.terminus/terminus-dependencies

# Add phpcs for use in checking code style
RUN mkdir ~/phpcs && cd ~/phpcs && COMPOSER_BIN_DIR=/usr/local/bin composer require squizlabs/php_codesniffer:^2.7

# Add phpunit for unit testing
RUN mkdir ~/phpunit && cd ~/phpunit && COMPOSER_BIN_DIR=/usr/local/bin composer require phpunit/phpunit

# Add bats for functional testing
RUN git clone https://github.com/sstephenson/bats.git; bats/install.sh /usr/local

# Add Behat for more functional testing
RUN mkdir ~/behat && \
    cd ~/behat && \
    composer init --no-interaction && \
    composer config policy.advisories.block false && \
    COMPOSER_BIN_DIR=/usr/local/bin \
    composer require \
        "behat/behat:^3.5" \
        "behat/mink:*" \
        "behat/mink-extension:^2.2" \
        "behat/mink-goutte-driver:^1.2" \
        "drupal/drupal-extension:*"
