# Webserver Setup Scripts

Automated shell scripts for setting up web servers with common configurations on Ubuntu/Debian, Arch Linux and Gentoo (including WSL2). The distribution is detected automatically.

## Features

- **Server Stack Installation**
  - LAMP (Linux, Apache, MySQL/MariaDB, PHP)
  - LEMP (Linux, Nginx, MySQL/MariaDB, PHP)
- **Virtual Host Management**
  - Apache and Nginx virtual host creation, listing and deletion
  - Automatic configuration for different distributions
  - PHP-FPM auto-detected for Nginx vhosts (`-p` to disable)
- **SSL Certificate Management**
  - mkcert certificates trusted by your browser (default), self-signed as fallback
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

Optional: put your webmaster e-mail (Apache `ServerAdmin`, Let's Encrypt) in a `.env` next to `weser`:

```bash
echo 'WEBMASTER_EMAIL=you@example.com' > .env
```

## Quick Start

### Using weser (Recommended)

```bash
# Install LAMP stack
sudo weser lamp

# Install LEMP stack
sudo weser lemp

# Install Docker and Docker Compose
sudo weser docker

# Create virtual host
sudo weser vhost -n example.com

# Create virtual host with SSL
sudo weser vhost -n example.com -l

# Create static (no PHP) Nginx virtual host
sudo weser vhost -n example.com -p

# List / delete virtual hosts
weser vhost list
sudo weser delete vhost -n example.com

# Show installed stack components
weser info

# Dashboard (without sudo: stacks and websites are view only)
sudo weser tui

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

## Dashboard

`sudo weser tui` shows LAMP, LEMP, Docker containers and every weser vhost, refreshed every 10 seconds. Select a stack or container with the arrow keys and press Enter to start or stop it. If it is not installed yet, Enter offers to install it: the normal installer runs in the terminal, then the dashboard returns. Enter on a website turns only that site on or off: its config is taken out of use (Debian: `sites-enabled` link removed; Arch/Gentoo: renamed to `*.conf.disabled`), tested, and the web server reloaded. Files, certificate and database stay. A request for a turned-off site may still get the web server's default site. A website is "up" when it answers a local request with a status below 500; these checks appear in its access log.

LAMP and LEMP can be installed together, but Apache and Nginx cannot both listen on ports 80/443. The dashboard offers to switch from one to the other. To run both, give one of them other ports (e.g. 8080/8443) in its config and vhosts. MariaDB is shared and keeps running while either stack is up.

## Certificates

Certificates live in `~/.local/certs/<domain>/` of the user who ran the command, even under `sudo`. `weser vhost -l` creates them as that user, so mkcert uses your own local CA (trusted after `mkcert -install`) and the files stay yours. Certificates in a custom `-k` directory are created as root.

If older runs left root-owned files there, fix them once:

```bash
sudo chown -R "$USER": ~/.local/certs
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
