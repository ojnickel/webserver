#!/usr/bin/env bash

# Terminal dashboard: install and start/stop LAMP, LEMP and Docker, turn websites on/off and show which respond.

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

REFRESH=10   # seconds between automatic refreshes

declare -A SVC=(
    [apache]="apache2 httpd"
    [nginx]="nginx"
    [mariadb]="mariadb mysql mysqld"
    [docker]="docker"
)
declare -A STATE=()                       # service -> up|down|missing
ROW_KIND=(); ROW_NAME=(); ROW_STATE=(); ROW_TEXT=()
SEL=0; TOP=0; MSG=""

usage() {
    echo "Usage: weser tui   (use sudo to start/stop services)"
    exit "${1:-1}"
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------
# Asks the init system, not pgrep: container processes are visible on the host too.
svc_state() {
    local name
    for name in "$@"; do
        _svc_exists "$name" || continue
        if svc status "$name" </dev/null &>/dev/null; then echo up; else echo down; fi
        return
    done
    echo missing
}

stack_parts() {
    if [[ "$1" == lamp ]]; then echo "mariadb apache"; else echo "mariadb php-fpm nginx"; fi
}

stack_web() {
    if [[ "$1" == lamp ]]; then echo apache; else echo nginx; fi
}

stack_state() {
    local part web="${STATE[$(stack_web "$1")]}"
    [[ "$web" == up ]] || { echo "$web"; return; }
    for part in $(stack_parts "$1"); do
        [[ "${STATE[$part]}" == up ]] || { echo partial; return; }
    done
    echo up
}

add_row() {
    ROW_KIND+=("$1"); ROW_NAME+=("$2"); ROW_STATE+=("$3"); ROW_TEXT+=("$4")
}

add_stack_row() {
    local part text=""
    for part in $(stack_parts "$1"); do text+="$part: ${STATE[$part]}  "; done
    add_row stack "$1" "$(stack_state "$1")" "$text"
}

vhost_port() {
    sed -nE 's/^[[:space:]]*(listen[[:space:]]+|<VirtualHost [^>]*:)([0-9]+).*/\2/p' "$1" 2>/dev/null | head -1
}

# Prints "<up|down> <http code>"; any answer below 500 counts as up.
probe() {
    local scheme="$1" domain="$2" port="$3" code
    code=$(curl -skI -m 2 --noproxy '*' -o /dev/null -w '%{http_code}' \
        --resolve "$domain:$port:127.0.0.1" "$scheme://$domain:$port/")
    if [[ "$code" =~ ^[1-4] ]]; then echo "up $code"; else echo "down ${code:-000}"; fi
}

add_site_rows() {
    local server domain http https enabled _ scheme port conf i=0 state code
    local -a servers=() urls=()
    for server in nginx apache; do
        set_vhost_paths "$server"
        while read -r domain http https enabled _; do
            scheme=http; [[ "$https" == yes ]] && scheme=https
            conf="$VHOST_AVAIL_DIR/${domain}_$scheme$VHOST_SUFFIX"
            [[ -f "$conf" ]] || conf+="$VHOST_OFF"
            port=$(vhost_port "$conf")
            [[ -n "$port" ]] || { port=80; [[ "$scheme" == https ]] && port=443; }
            servers[i]=$server; urls[i]="$scheme://$domain:$port"
            if [[ "$enabled" != yes ]]; then
                echo "disabled" > "$TMP/$i"
            # Without this check the other web server's answer would count as this site's.
            elif [[ "${STATE[$server]}" != up ]]; then
                echo "down $server-down" > "$TMP/$i"
            else
                probe "$scheme" "$domain" "$port" > "$TMP/$i" &
            fi
            i=$((i + 1))
        done < <("$SCRIPT_DIR/list-vhost.sh" -s "$server" 2>/dev/null | tail -n +2)
    done
    wait
    local n
    for ((n = 0; n < i; n++)); do
        read -r state code < "$TMP/$n"
        [[ "$code" == 000 ]] && code="no answer"
        add_row site "${urls[n]}" "$state" "${servers[n]}  $code"
    done
}

add_docker_rows() {
    command -v docker &>/dev/null || { add_row docker docker missing ""; return; }
    # Don't call docker while its service is down: docker.socket would start it again.
    [[ "${STATE[docker]}" == down ]] && { add_row docker docker down ""; return; }
    local list name state status ports
    if ! list=$(timeout 5 docker ps -a --format '{{.Names}}|{{.State}}|{{.Status}}|{{.Ports}}' 2>&1); then
        add_row docker docker "${STATE[docker]}" "cannot list containers: ${list%%$'\n'*}"
        return
    fi
    add_row docker docker up ""
    while IFS='|' read -r name state status ports; do
        [[ -n "$name" ]] || continue
        case "$state" in
            running)           state=up ;;
            paused|restarting) state=partial ;;
            *)                 state=down ;;
        esac
        add_row container "$name" "$state" "$status  $ports"
    done <<< "$list"
}

refresh() {
    local name
    for name in "${!SVC[@]}"; do
        # shellcheck disable=SC2086 # candidate list is intentionally split
        STATE[$name]=$(svc_state ${SVC[$name]})
    done
    ROW_KIND=(); ROW_NAME=(); ROW_STATE=(); ROW_TEXT=()
    add_stack_row lamp
    add_stack_row lemp
    add_docker_rows
    add_site_rows
    ((SEL < ${#ROW_KIND[@]})) || SEL=$((${#ROW_KIND[@]} - 1))
}

# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------
# run <label> <command>...   Logs to a file: a started daemon can keep a pipe open forever.
run() {
    local label="$1"; shift
    MSG="$label..."; draw
    if "$@" </dev/null &> "$TMP/log"; then
        MSG="$label: done"
    else
        MSG="$label failed: $(grep -v '^[[:space:]]*$' "$TMP/log" | tail -1)"
        return 1
    fi
}

ask() {
    MSG="$1"; draw
    ANSWER=""
    read -rsn1 ANSWER
    MSG="Cancelled."
}

service_do() {
    # shellcheck disable=SC2086 # candidate list is intentionally split
    run "$1 $2" svc "$1" ${SVC[$2]}
}

stack_up() {
    local part
    for part in $(stack_parts "$1"); do
        [[ "${STATE[$part]}" == up ]] || service_do start "$part" || return 1
    done
    MSG="${1^^} is up."
}

# stack_down <stack> [keep-db]
stack_down() {
    local other=lemp part
    [[ "$1" == lemp ]] && other=lamp
    # Web server first, database last.
    for part in $(stack_parts "$1" | tr ' ' '\n' | tac); do
        [[ "${STATE[$part]}" == up ]] || continue
        # MariaDB is shared: leave it running for the other stack.
        [[ "$part" == mariadb && ( -n "${2:-}" || "${STATE[$(stack_web "$other")]}" == up ) ]] && continue
        service_do stop "$part" || return 1
    done
    MSG="${1^^} is down."
}

# run_installer <lamp|lemp|docker>   Leaves the dashboard so the installer can ask its questions.
run_installer() {
    local rc
    trap : INT   # Ctrl-C stops the installer, not the dashboard
    leave_screen
    "$SCRIPT_DIR/create-$1.sh"; rc=$?
    echo
    read -r -p "Press Enter to return to the dashboard. "
    enter_screen
    trap 'exit 130' INT
    find_fpm_service
    refresh
    return "$rc"
}

install_stack() {
    local stack="$1" other=lemp web question
    [[ "$stack" == lemp ]] && other=lamp
    web=$(stack_web "$other")
    question="Install ${stack^^}?"
    [[ "${STATE[$web]}" == up ]] && question+=" $web will be stopped, both need ports 80/443."
    ask "$question [y/N]"
    [[ "$ANSWER" == [yY] ]] || return
    if [[ "${STATE[$web]}" != up ]]; then
        if run_installer "$stack"; then MSG="${stack^^} is installed."; else MSG="${stack^^} installation failed or was cancelled."; fi
        return
    fi
    stack_down "$other" keep-db || return
    if run_installer "$stack"; then
        MSG="${stack^^} is installed. $web is stopped but still starts at boot; disable one of them."
    elif [[ "${STATE[$(stack_web "$stack")]}" == up ]]; then
        MSG="${stack^^} installation did not finish. $web is stopped."
    elif stack_up "$other"; then
        MSG="${stack^^} installation failed or was cancelled. $web is running again."
    fi
}

toggle_stack() {
    local stack="$1" state other=lemp web part
    [[ "$stack" == lemp ]] && other=lamp
    state=$(stack_state "$stack")
    [[ $EUID -eq 0 ]] || { MSG="Installing, starting and stopping need root. Run: sudo weser tui"; return; }
    for part in $(stack_parts "$stack"); do
        [[ "${STATE[$part]}" != missing ]] || { install_stack "$stack"; return; }
    done
    if [[ "$state" == up ]]; then
        stack_down "$stack"
        return
    fi
    web=$(stack_web "$other")
    if [[ "$state" == down && "${STATE[$web]}" == up ]]; then
        ask "$web is running and normally owns ports 80/443. [s]witch to ${stack^^}, run [b]oth, any other key cancels"
        case "$ANSWER" in
            s|S) stack_down "$other" keep-db || return
                 stack_up "$stack" || MSG+=" ($web is stopped)"
                 return ;;
            b|B) ;;
            *) return ;;
        esac
    fi
    stack_up "$stack"
}

# set_site <on|off> <nginx|apache> <domain>
# Moves the site's config in or out of use, tests the whole config, undoes the move if it is bad.
# Subshell body: the shared helpers call exit on errors.
set_site() (
    action="$1" server="$2" domain="$3"
    links=(); targets=()
    validate_domain "$domain"
    set_vhost_paths "$server"

    undo() {
        local i
        for i in "${!links[@]}"; do
            if [[ "$DISTRO" != debian ]]; then mv "${targets[i]}" "${links[i]}"
            elif [[ "$action" == on ]]; then rm -f "${links[i]}"
            else ln -s "${targets[i]}" "${links[i]}"; fi
        done
        die "$1"
    }

    for scheme in http https; do
        conf="$VHOST_AVAIL_DIR/${domain}_$scheme$VHOST_SUFFIX"
        if [[ "$DISTRO" == debian ]]; then
            from="$VHOST_ENABLED_DIR/${conf##*/}"
            if [[ "$action" == on ]]; then
                [[ -f "$conf" && ! -e "$from" ]] || continue
                to="$conf"
                ln -sf "$to" "$from" || undo "cannot enable $from"
            else
                [[ -e "$from" || -L "$from" ]] || continue
                [[ -L "$from" ]] || undo "$from is a real file, not a link; not removing it."
                to=$(readlink "$from")
                rm -f "$from" || undo "cannot remove $from"
            fi
        else
            from="$conf" to="$conf$VHOST_OFF"
            [[ "$action" == on ]] && { from="$conf$VHOST_OFF"; to="$conf"; }
            [[ -f "$from" ]] || continue
            [[ ! -e "$to" ]] || undo "$to already exists"
            mv "$from" "$to" || undo "cannot rename $from"
        fi
        links+=("$from"); targets+=("$to")
    done
    ((${#links[@]})) || die "no config to change for $domain."

    if [[ "$server" == nginx ]]; then
        test_cmd=(nginx -t)
    else
        test_cmd=("$(command -v apachectl || command -v apache2ctl)" configtest)
    fi
    out=$("${test_cmd[@]}" 2>&1) \
        || undo "config test failed, change undone: $(grep -m1 -iE 'emerg|error' <<< "$out")"
    [[ "${STATE[$server]}" != up ]] || svc reload "$SERVICE_NAME"
)

toggle_site() {
    local domain="${ROW_NAME[SEL]#*://}" server="${ROW_TEXT[SEL]%% *}" action=off
    domain="${domain%:*}"
    [[ $EUID -eq 0 ]] || { MSG="Turning websites on/off needs root. Run: sudo weser tui"; return; }
    [[ "${ROW_STATE[SEL]}" == disabled ]] && action=on
    run "turn $action $domain" set_site "$action" "$server" "$domain"
}

docker_stop() {
    svc stop docker || return 1
    # The socket unit would start the daemon again on the next docker command.
    if has_systemd && systemctl is-active -q docker.socket; then systemctl stop docker.socket; fi
}

toggle_docker() {
    [[ $EUID -eq 0 ]] || { MSG="Installing, starting and stopping need root. Run: sudo weser tui"; return; }
    if ! command -v docker &>/dev/null; then
        ask "Install Docker? [y/N]"
        [[ "$ANSWER" == [yY] ]] || return
        if run_installer docker; then MSG="Docker is installed."; else MSG="Docker installation failed or was cancelled."; fi
        return
    fi
    [[ "${STATE[docker]}" != missing ]] || { MSG="No docker service found on this system."; return; }
    if [[ "${STATE[docker]}" == up ]]; then
        ask "Stop Docker and its running containers? [y/N]"
        [[ "$ANSWER" == [yY] ]] && run "stop docker" docker_stop
    else
        service_do start docker
    fi
}

toggle_selected() {
    local name="${ROW_NAME[SEL]}"
    case "${ROW_KIND[SEL]}" in
        stack)  toggle_stack "$name" ;;
        docker) toggle_docker ;;
        container)
            case "${ROW_STATE[SEL]}" in
                up)   run "stop $name" docker stop "$name" ;;
                down) run "start $name" docker start "$name" ;;
                *)    MSG="$name is paused or restarting; handle it with docker directly." ;;
            esac ;;
        site) toggle_site ;;
    esac
    # Drop keys typed while the action ran.
    while read -rsn1 -t 0.01; do :; done
}

# ---------------------------------------------------------------------------
# Screen
# ---------------------------------------------------------------------------
draw() {
    local rows cols i line color height prev="" title out
    local -a lines=()
    read -r rows cols < <(stty size 2>/dev/null)
    ((${rows:-0} > 0)) || rows=24
    ((${cols:-0} > 0)) || cols=80

    local sel_line=0
    for i in "${!ROW_KIND[@]}"; do
        case "${ROW_KIND[i]}" in
            stack) title="STACKS" ;;
            site)  title="WEBSITES" ;;
            *)     title="DOCKER" ;;
        esac
        if [[ "$title" != "$prev" ]]; then
            lines+=("" $'\e[1m'"$title"$'\e[0m')
            prev="$title"
        fi
        case "${ROW_STATE[i]}" in
            up)      color=$'\e[32m' ;;
            down)    color=$'\e[31m' ;;
            partial) color=$'\e[33m' ;;
            *)       color=$'\e[2m' ;;
        esac
        title="${ROW_NAME[i]}"; [[ "${ROW_KIND[i]}" == stack ]] && title="${title^^}"
        printf -v line '%-34s %s' "$title" "${ROW_TEXT[i]}"
        line="${line:0:$((cols > 12 ? cols - 12 : 0))}"
        [[ $i -eq $SEL ]] && { line=$'\e[7m'"$line"$'\e[0m'; sel_line=${#lines[@]}; }
        printf -v line ' %s%-8s\e[0m %s' "$color" "${ROW_STATE[i]}" "$line"
        lines+=("$line")
    done
    [[ "$prev" == WEBSITES ]] || lines+=("" $'\e[1mWEBSITES\e[0m' " none")

    height=$((rows - 4)); ((height > 0)) || height=1
    ((sel_line < TOP + height)) || TOP=$((sel_line - height + 1))
    ((sel_line >= TOP)) || TOP=$sel_line
    [[ $SEL -eq 0 ]] && TOP=0

    line="weser - web server status"
    [[ $EUID -eq 0 ]] || line+="  (stacks and websites are view only, use sudo to change them)"
    out=$'\e[H\e[1m'"${line:0:cols}"$'\e[0m\e[K\n'
    for ((i = TOP; i < TOP + height; i++)); do out+="${lines[i]:-}"$'\e[K\n'; done
    out+=$'\e[K\n'"${MSG:0:cols}"$'\e[K\n'
    line="up/down select  enter install, start/stop, on/off  r refresh  q quit"
    out+="${line:0:cols}"$'\e[K'
    printf '%s' "$out"
}

enter_screen() {
    stty -echo
    printf '\e[?1049h\e[?25l\e[2J\e[HLoading...'
}

leave_screen() {
    printf '\e[?25h\e[?1049l'
    stty "$STTY_SAVED"
}

cleanup() {
    leave_screen
    rm -rf "$TMP"
}

# The service name contains the PHP version, which an installation can change.
find_fpm_service() {
    SVC[php-fpm]=$(php_fpm_service_candidates "$(php -n -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;' 2>/dev/null)" | xargs)
}

main() {
    [[ $# -eq 0 ]] || { [[ "$1" =~ ^(-h|--help)$ ]] && usage 0; usage; }
    [[ -t 0 && -t 1 ]] || die "weser tui needs an interactive terminal."
    command -v curl &>/dev/null || die "curl is required to check the websites."
    detect_distro
    find_fpm_service

    TMP=$(mktemp -d) || die "cannot create a temporary directory."
    STTY_SAVED=$(stty -g)
    trap cleanup EXIT
    trap 'exit 130' INT TERM HUP
    enter_screen

    local key rest rc
    refresh
    while true; do
        draw
        read -rsn1 -t "$REFRESH" key; rc=$?
        if ((rc > 128)); then refresh; continue; fi
        ((rc == 0)) || break   # terminal closed
        if [[ "$key" == $'\e' ]]; then
            rest=""
            read -rsn2 -t 0.05 rest
            key="$rest"
        fi
        case "$key" in
            '[A'|OA|k) ((SEL > 0)) && SEL=$((SEL - 1)) ;;
            '[B'|OB|j) ((SEL < ${#ROW_KIND[@]} - 1)) && SEL=$((SEL + 1)) ;;
            '')        [[ -n "${rest+x}" && -z "$rest" ]] || { toggle_selected; refresh; } ;;
            r)         MSG=""; refresh ;;
            q)         break ;;
        esac
        unset rest
    done
}

# Sourced by the test: only define the functions.
[[ "${BASH_SOURCE[0]}" == "$0" ]] || return 0
main "$@"
