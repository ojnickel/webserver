# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This repository contains shell scripts for automated server setup and configuration. The primary purpose is to streamline the deployment of web servers with common configurations across different Linux distributions.

## Core Scripts and Usage

### Server Stack Installation
- `./src/create-lamp.sh` - Sets up Linux, Apache, MySQL/MariaDB, PHP stack
- `./src/create-lemp.sh` - Sets up Linux, Nginx, MySQL/MariaDB, PHP stack

Both scripts:
- Auto-detect Ubuntu/Debian, Arch or Gentoo (via `src/lib/common.sh`)
- Require root privileges (run with sudo)
- Auto-detect the latest installable PHP version
- Configure package repositories and install dependencies
- Set up database security

### Virtual Host Management
- `./src/create-vhost.sh` - Creates Apache or Nginx virtual hosts with SSL support

Usage: `sudo ./src/create-vhost.sh -n <domain_name> [options]`

Key options:
- `-n` Domain name (required)
- `-s` Web server (nginx|apache, default: nginx)
- `-t` Document root (optional, defaults to /var/www/html/<domain_name>)
- `-l` Enable SSL (mkcert or self-signed)
- `-a` Server alias
- `-k` SSL directory (default: ~/.local/certs/)

### SSL Certificate Generation
- `./src/create-ssl-cert.sh` - Generates self-signed certificates or configures Let's Encrypt

Usage: `./src/create-ssl-cert.sh -d <domain_name> [options]`

Key options:
- `-d` Domain name (required)
- `-t` Certificate type (1=self-signed, 2=Let's Encrypt, 3=mkcert, default: 3)
- `-a` Extra SAN names
- `-m` E-mail for Let's Encrypt
- `-w` Web server for Certbot (nginx|apache|none)
- `-k` Key size (default: 4096)
- `-v` Validity days (default: 365)

### Docker Projects (DDEV-like)
- `./src/project.sh` (`weser project init|up|down|rm [-y]|list|status|wp`) - one Docker Compose stack per project behind a shared Traefik proxy; services per project: nginx (web, Traefik labels) + PHP-FPM (`wordpress:fpm`/`php:fpm`) + MariaDB + Redis; no root needed, requires `mkcert`; `wp` runs WP-CLI via a `cli` service (`wordpress:cli`, compose profile `cli`, host uid) and keeps stdout clean (`--progress quiet`) because ww-wpms uses it as `WP_CLI_PATH`
- `init -t wp|php|static [-n name]` writes `.weser/compose.yml` and `.weser/.env` in the current directory; host is always `<name>.localhost` with a per-project mkcert cert
- Proxy and certs live in `~/.local/share/weser/proxy`; all three types tested end to end; nginx config is written to `.weser/nginx.conf` (sets `HTTPS on` for FastCGI); the PHP entrypoint remaps www-data to the host uid/gid (`APACHE_RUN_USER=#uid` silently leaves workers as root)

## Architecture

### Distribution Support
The scripts support three distribution families with different package managers and service management:
- **Debian family** (Ubuntu, Debian, derivatives): apt, sites-available/sites-enabled
- **Arch family**: pacman, `/etc/nginx/conf.d/*.conf`, `/etc/httpd/conf/vhosts.d/*.conf`
- **Gentoo**: emerge, `/etc/nginx/conf.d/*.conf`, `/etc/apache2/vhosts.d/*.conf`
- Shared helpers live in `src/lib/common.sh` (detection, paths, service control, validation, hosts file, WSL) and `src/lib/install.sh` (package install). Scripts source them via `SCRIPT_DIR`.
- Service control goes through `svc`/`svc_enable` (systemd, OpenRC or `service`).
- All user input (domain, aliases, paths, e-mail) must pass the `validate_*` helpers before it is written into configs or used in `rm`/hosts edits.

### Web Server Configuration
- **Nginx**: sites-available/sites-enabled (Debian) or conf.d (Arch/Gentoo; the scripts add the `include` to nginx.conf)
- **Apache**: sites-available/sites-enabled (Debian), vhosts.d (Gentoo) or conf/vhosts.d (Arch)

### SSL Integration
- Certificates stored in `~/.local/certs/<domain>/` of the invoking user (even under sudo); mkcert by default, self-signed with SAN as fallback
- Let's Encrypt integration via Certbot with automatic web server configuration

### Host File Management
- Automatic /etc/hosts entries for local development
- WSL2: only /etc/hosts is edited (no Windows hosts file, no admin rights needed); warns about `generateHosts`
- WSL2: `weser vhost -n foo.test` also serves `foo.test.localhost` (Windows browsers resolve `*.localhost` without a hosts entry)

## File Structure
- Main scripts in `src/` directory
- Configuration dispatcher: `weser` command in repository root
- Example configuration: `kpx.nickel.icu_http` (Nginx vhost with SSL and basic auth)
- Generated certificates: `~/.local/certs/`
- Web document roots: `/var/www/html/<domain_name>/`
- Log files: `/var/log/{nginx|apache2|httpd}/<domain>_{access|error}.log`

## Development Notes
- All scripts include distribution auto-detection
- Root privilege validation before execution
- Interactive prompts for missing required parameters
- Comprehensive error handling and validation
- Modular functions for reusability across different server types