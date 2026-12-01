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
