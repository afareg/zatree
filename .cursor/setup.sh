#!/usr/bin/env bash
#
# Idempotent environment bootstrap for the Zatree Zabbix plugin.
#
# Zatree is a legacy PHP frontend plugin for Zabbix 2.x. Its vendored
# PhpZabbixApi client relies on behaviour (e.g. array_key_exists() on objects)
# that was removed in PHP 8, so PHP 7.4 is the newest interpreter that runs it.
# It is served like production through Apache + mod_php (the plugin issues
# server-to-server calls to Zabbix's api_jsonrpc.php, which a single-threaded
# dev server cannot satisfy).
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- PHP 7.4 (from the ondrej/php PPA) + Apache -----------------------------
if ! ls /etc/apt/sources.list.d/ 2>/dev/null | grep -qi ondrej; then
  sudo add-apt-repository -y ppa:ondrej/php
fi
sudo apt-get update -y

sudo apt-get install -y --no-install-recommends \
  php7.4-cli php7.4-gd php7.4-xml php7.4-mbstring php7.4-mysql php7.4-bcmath php7.4-gettext \
  apache2 libapache2-mod-php7.4

# Make PHP 7.4 the default CLI + Apache module.
sudo update-alternatives --set php /usr/bin/php7.4
sudo a2dismod -q -f php8.3 mpm_event 2>/dev/null || true
sudo a2enmod -q php7.4 mpm_prefork

# --- Apache vhost serving the repository at :8080 ---------------------------
sudo tee /etc/apache2/sites-available/zatree.conf >/dev/null <<CONF
Listen 8080
<VirtualHost *:8080>
    DocumentRoot ${REPO_DIR}
    DirectoryIndex index.php
    <Directory ${REPO_DIR}>
        Options +Indexes +FollowSymLinks
        AllowOverride None
        Require all granted
    </Directory>
    ErrorLog \${APACHE_LOG_DIR}/zatree_error.log
    CustomLog \${APACHE_LOG_DIR}/zatree_access.log combined
</VirtualHost>
CONF
sudo a2dissite -q 000-default 2>/dev/null || true
sudo a2ensite -q zatree
sudo apache2ctl configtest

# --- Sanity: syntax-check every plugin PHP source ---------------------------
php_lint_ok=1
while IFS= read -r -d '' f; do
  if ! php -l "$f" >/dev/null 2>&1; then
    echo "PHP syntax error in: $f"
    php -l "$f" || true
    php_lint_ok=0
  fi
done < <(find "${REPO_DIR}/zabbix-2.0.x" "${REPO_DIR}/zabbix-2.2.x" -name '*.php' -print0)
[ "$php_lint_ok" -eq 1 ] && echo "PHP lint: all plugin sources OK"

echo "Environment ready: PHP $(php -r 'echo PHP_VERSION;') + Apache serving ${REPO_DIR} on :8080"
