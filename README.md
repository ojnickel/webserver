# Webserver Setup Scripts

Automated shell scripts for setting up web servers with common configurations on Ubuntu/Debian, Arch Linux and Gentoo (including WSL2). The distribution is detected automatically.

## Features

- **Server Stack Installation**
  - LAMP (Linux, Apache, MySQL/MariaDB, PHP)
  - LEMP (Linux, Nginx, MySQL/MariaDB, PHP)
- **Virtual Host Management**
  - Apache and Nginx virtual host creation
  - Automatic configuration for different distributions
- **SSL Certificate Management**
  - Self-signed certificates (local development)
  - Let's Encrypt integration with Certbot
  - Automatic HTTPS configuration
- **Unified Command Interface**
  - `weser` dispatcher for all scripts
  - Simplified command syntax
  - Consistent help system

## Installation

Install the `weser` command dispatcher to your PATH:

```bash
./install.sh
```

This will install `weser` to `~/.local/bin` and provide instructions for adding it to your PATH.

## Quick Start

### Using weser (Recommended)

```bash
# Install LAMP stack
weser lamp

# Install LEMP stack
weser lemp

# Create virtual host
weser vhost -n example.com

# Create virtual host with SSL
weser vhost -n example.com -l

# Generate SSL certificate
weser ssl -d example.com

# Get help
weser --help
weser vhost --help
```

### Direct Script Usage

```bash
# Install LAMP Stack
sudo ./src/create-lamp.sh

# Install LEMP Stack
sudo ./src/create-lemp.sh

# Create Virtual Host
sudo ./src/create-vhost.sh -n example.com -l

# Generate SSL Certificate
./src/create-ssl-cert.sh -d example.com -t 1
```

## Docker projects (`weser project`)

A small DDEV-like tool: one Docker Compose stack per project behind a shared **Caddy** proxy (`caddy-docker-proxy`). Local sites get `https://<name>.localhost` with Caddy's internal CA; real domains get Let's Encrypt automatically.

```bash
cd ~/sites/blog
weser project init -t wp            # wp | php | static (default: wp)
weser project up                    # https://blog.localhost
weser project list
weser project down                  # stop, keep database
weser project rm                    # stop and delete database volume

# VPS / public domain (DNS A record must point at the server, ports 80+443 open)
weser project init -t wp -d site.example.com
weser project up
```

Options for `init`: `-t` type, `-n` name (default: directory name), `-d` domain (default: `<name>.localhost`).
Generated files live in `.weser/` of the project (add it to `.gitignore`); the proxy lives in `~/.local/share/weser/proxy`.

| Type | Image | Database |
|------|-------|----------|
| `wp` | `wordpress:apache` | MariaDB 11 (user/password/db: `wp`) |
| `php` | `php:apache` (no `mysqli`; build your own image if needed) | MariaDB 11 |
| `static` | `nginx:alpine` | none |

Notes:
- Needs Docker with the `docker compose` plugin; ports 80 and 443 must be free (stop host nginx/Apache).
- Browser trust for `*.localhost`: Caddy's CA is not installed in your browser. Copy `/data/caddy/pki/authorities/local/root.crt` out of the proxy container and trust it once, or use `curl -k`.
- The proxy mounts the Docker socket. Local use only unless you harden it.
- The default DB password is `wp`; change it in `.weser/compose.yml` before exposing a site.
- Tested on Arch/WSL2: `static`, `wp` and `php` (Apache workers run as `www-data` remapped to your uid, so files stay yours); Gentoo and Ubuntu are untested.
- Alternatives: branch `try-traefik-apache` (Traefik + `mkcert`, browser-trusted local certs); branch `try-traefik-nginx` (Traefik + nginx + PHP-FPM + Redis).

## Supported Distributions

Detected automatically from `/etc/os-release` (`ID` and `ID_LIKE`, so derivatives such as Mint, Pop!_OS, Manjaro or EndeavourOS work too):

| Family | Packages | PHP source | nginx vhosts | Apache vhosts |
|---|---|---|---|---|
| Ubuntu | apt | Ondrej PPA (latest) | `sites-available` + `sites-enabled` | `sites-available` + `sites-enabled` |
| Debian | apt | Debian repos | `sites-available` + `sites-enabled` | `sites-available` + `sites-enabled` |
| Arch | pacman (`-Syu`) | Arch repos (single version) | `/etc/nginx/conf.d/*.conf` | `/etc/httpd/conf/vhosts.d/*.conf` |
| Gentoo | emerge | best visible `dev-lang/php` slot | `/etc/nginx/conf.d/*.conf` | `/etc/apache2/vhosts.d/*.conf` |

Services are managed with systemd, OpenRC or `service`, whichever is present.

### WSL2 notes

- **systemd**: services need systemd (`[boot] systemd=true` in `/etc/wsl.conf`, then `wsl --shutdown`). Without it the scripts fall back to `service`/init scripts.
- **hosts file**: only `/etc/hosts` inside WSL is edited (the Windows hosts file needs admin rights). WSL regenerates `/etc/hosts` on start unless `generateHosts = false` is set under `[network]` in `/etc/wsl.conf`.
- **`.localhost` alias**: under WSL, `weser vhost -n foo.test` also serves `foo.test.localhost` (added to the cert too). Windows browsers resolve `*.localhost` to 127.0.0.1 on their own, so open that name from Windows.
- **mkcert**: the Linux mkcert CA is not trusted by Windows browsers; import `rootCA.pem` into your Windows user store (the script prints the `certutil -user` command, no admin needed).

## Requirements

- Root privileges (scripts must be run with sudo)
- Internet connection for package installation
- For Let's Encrypt: Domain must resolve to server's IP address
