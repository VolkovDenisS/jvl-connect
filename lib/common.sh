#!/usr/bin/env bash

if [[ -n "${NO_COLOR:-}" || ! -t 1 ]]; then
    JVL_GREEN='' JVL_MAGENTA='' JVL_DIM='' JVL_BOLD='' JVL_RESET='' JVL_CLEAR=''
else
    JVL_GREEN=$'\033[0;32m'
    JVL_MAGENTA=$'\033[0;35m'
    JVL_DIM=$'\033[2m'
    JVL_BOLD=$'\033[1m'
    JVL_RESET=$'\033[0m'
    JVL_CLEAR=$'\033[H\033[2J'
fi

jvl_header() {
    printf '%s\n%s▎ %s%s%s\n' "$JVL_CLEAR" "$JVL_MAGENTA" "$JVL_BOLD" "$1" "$JVL_RESET"
    printf '%s%s%s\n' "$JVL_MAGENTA" '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━' "$JVL_RESET"
}

# Consistent "  N) icon  text" line for numbered menu choices. The number is
# right-aligned to 2 columns so a menu with a 10+ item still lines up.
jvl_menu_item() {
    local number="$1" icon="$2" text="$3"
    printf '  %s%2s)%s %s  %s\n' "$JVL_MAGENTA$JVL_BOLD" "$number" "$JVL_RESET" "$icon" "$text"
}

# Pause before a caller loops back to a jvl_header screen that would
# otherwise instantly clear away whatever was just printed above.
jvl_press_enter() {
    printf '\n  %s' "$(jvl_text 'Press Enter to continue...' 'Нажмите Enter для продолжения...')"
    read -r _ || true
}

jvl_info() { printf '  💡  %s\n' "$*"; }
jvl_ok() { printf '  ✅  %s\n' "$*"; }
jvl_warn() { printf '  ⚠️  %s\n' "$*" >&2; }
jvl_error() { printf '  ❌  %s\n' "$*" >&2; }

jvl_read_choice() {
    local prompt="$1" min="$2" max="$3" value
    while true; do
        printf '  %s [%s-%s]: ' "$prompt" "$min" "$max" >&2
        read -r value || return 1
        if [[ "$value" =~ ^[0-9]+$ ]] && (( value >= min && value <= max )); then
            printf '%s' "$value"
            return 0
        fi
        jvl_error "$(jvl_text "Enter a number from ${min} to ${max}." "Введите число от ${min} до ${max}.")"
    done
}

jvl_confirm() {
    local prompt="$1" answer
    printf '  %s [y/N]: ' "$prompt" >&2
    read -r answer || return 1
    [[ "${answer,,}" == y || "${answer,,}" == yes || "${answer,,}" == д || "${answer,,}" == да ]]
}

jvl_normalize_host() {
    local value="$1"
    value="${value#http://}"
    value="${value#https://}"
    value="${value%%/*}"
    value="${value%.}"
    printf '%s' "${value,,}"
}

jvl_valid_hostname() {
    local host="$1"
    [[ ${#host} -le 253 ]] || return 1
    [[ "$host" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$ ]]
}

jvl_public_ipv4() {
    local endpoint result
    for endpoint in https://api.ipify.org https://ifconfig.me/ip; do
        result="$(curl -4fsS --connect-timeout 5 --max-time 10 "$endpoint" 2>/dev/null || true)"
        if [[ "$result" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
            printf '%s' "$result"
            return 0
        fi
    done
    return 1
}

jvl_geoip_country() {
    local ip="$1" endpoint response
    for endpoint in "https://ipwho.is/${ip}" "https://ipapi.co/${ip}/json/"; do
        response="$(curl -4fsS --connect-timeout 5 --max-time 8 "$endpoint" 2>/dev/null)" || continue
        python3 -c '
import json, sys
try:
    d = json.loads(sys.argv[1])
except ValueError:
    sys.exit(1)
if d.get("success") is False or d.get("error"):
    sys.exit(1)
cc = str(d.get("country_code") or d.get("countryCode") or d.get("country") or "").strip().upper()
name = str(d.get("country_name") or d.get("countryName") or d.get("country") or cc).strip()
if len(cc) != 2 or not cc.isalpha():
    sys.exit(1)
print(f"{cc}|{name}")
' "$response" 2>/dev/null && return 0
    done
    return 1
}

jvl_resolve_ipv4() {
    local host="$1"
    if command -v getent >/dev/null 2>&1; then
        getent ahostsv4 "$host" 2>/dev/null | awk '{print $1}' | sort -u
    elif command -v dig >/dev/null 2>&1; then
        dig +short A "$host" 2>/dev/null | awk '/^([0-9]{1,3}\.){3}[0-9]{1,3}$/'
    elif command -v host >/dev/null 2>&1; then
        host -t A "$host" 2>/dev/null | awk '/has address/ {print $NF}'
    else
        return 2
    fi
}

jvl_check_owned_domain() {
    local domain="$1" server_ip records
    server_ip="$(jvl_public_ipv4)" || {
        jvl_error "$(jvl_text 'Could not determine the VPS public IPv4 address.' 'Не удалось определить публичный IPv4 VPS.')"
        return 1
    }
    records="$(jvl_resolve_ipv4 "$domain")" || {
        jvl_error "$(jvl_text 'DNS validation failed.' 'Не удалось выполнить DNS-проверку.')"
        return 1
    }
    if grep -Fxq "$server_ip" <<<"$records"; then
        jvl_ok "$(jvl_text "DNS ${domain} points to ${server_ip}." "DNS ${domain} указывает на ${server_ip}.")"
        return 0
    fi
    jvl_error "$(jvl_text "DNS ${domain} does not point to VPS ${server_ip}." "DNS ${domain} не указывает на VPS ${server_ip}.")"
    local records_line="${records//$'\n'/, }"
    jvl_info "$(jvl_text "Resolved A records: ${records_line:-none}" "Получены A-записи: ${records_line:-нет}")"
    return 1
}

jvl_read_hostname() {
    local prompt="$1" value
    while true; do
        printf '  %s: ' "$prompt" >&2
        read -r value || return 1
        value="$(jvl_normalize_host "$value")"
        if jvl_valid_hostname "$value"; then
            printf '%s' "$value"
            return 0
        fi
        jvl_error "$(jvl_text 'Enter a hostname without a path, for example example.com.' 'Введите hostname без пути, например example.com.')"
    done
}

jvl_valid_panel_username() {
    local value="$1"
    [[ "$value" =~ ^[A-Za-z0-9_.-]{1,64}$ ]]
}

jvl_read_panel_username() {
    local value
    while true; do
        printf '  %s: ' "$(jvl_text 'Panel username' 'Логин панели')" >&2
        read -r value || return 1
        if jvl_valid_panel_username "$value"; then
            printf '%s' "$value"
            return 0
        fi
        jvl_error "$(jvl_text 'Use 1-64 letters, digits, dot, underscore or hyphen.' 'Используйте 1-64 буквы, цифры, точку, подчёркивание или дефис.')"
    done
}

jvl_read_panel_password() {
    local value
    while true; do
        printf '  %s: ' "$(jvl_text 'Panel password (min 8 characters)' 'Пароль панели (минимум 8 символов)')" >&2
        read -r value || return 1
        if (( ${#value} < 8 )); then
            jvl_error "$(jvl_text 'Password must be at least 8 characters.' 'Пароль должен быть не короче 8 символов.')"
            continue
        fi
        printf '%s' "$value"
        return 0
    done
}

jvl_read_country_code() {
    local value
    while true; do
        printf '  %s: ' "$(jvl_text 'Country code for the flag, 2 letters e.g. DE (empty to skip)' 'Код страны для флага, 2 буквы, например DE (пусто — пропустить)')" >&2
        read -r value || return 1
        value="${value^^}"
        if [[ -z "$value" ]]; then
            printf ''
            return 0
        fi
        if [[ "$value" =~ ^[A-Z]{2}$ ]]; then
            printf '%s' "$value"
            return 0
        fi
        jvl_error "$(jvl_text 'Enter exactly 2 letters, for example DE.' 'Введите ровно 2 буквы, например DE.')"
    done
}

jvl_valid_port() {
    local port="$1"
    [[ "$port" =~ ^[0-9]+$ ]] || return 1
    (( port >= 1 && port <= 65535 ))
}

jvl_tcp_port_free() {
    local port="$1"
    ! ss -H -ltn "sport = :${port}" 2>/dev/null | grep -q .
}

jvl_progress_bar() {
    local current="$1" total="$2" label="$3" width=30 percent filled bar pad
    (( total > 0 )) || total=1
    (( current > total )) && current=$total
    percent=$(( current * 100 / total ))
    filled=$(( width * current / total ))
    printf -v bar '%*s' "$filled" ''
    printf -v pad '%*s' "$((width - filled))" ''
    printf '\r  [%s%s%s%s] %3d%%  %-40s' "$JVL_GREEN" "${bar// /#}" "$JVL_RESET" "${pad// /-}" "$percent" "$label"
    (( current >= total )) && printf '\n'
}

jvl_run_step() {
    local step_num="$1" step_total="$2" label="$3" logfile
    shift 3
    jvl_progress_bar "$((step_num - 1))" "$step_total" "$label"
    logfile="$(mktemp /tmp/jvl-step.XXXXXX)"
    if "$@" >"$logfile" 2>&1; then
        rm -f -- "$logfile"
        jvl_progress_bar "$step_num" "$step_total" "$label"
        return 0
    fi
    printf '\n'
    cat "$logfile" >&2
    rm -f -- "$logfile"
    return 1
}

jvl_read_reality_port() {
    local default_port="$1" caddy_enabled="$2" value
    while true; do
        printf '  %s [%s]: ' "$(jvl_text 'VLESS Reality TCP port' 'TCP-порт VLESS Reality')" "$default_port" >&2
        read -r value || return 1
        value="${value:-$default_port}"

        if ! jvl_valid_port "$value"; then
            jvl_error "$(jvl_text 'Port must be a number from 1 to 65535.' 'Порт должен быть числом от 1 до 65535.')"
            continue
        fi
        if [[ "$value" == 22 ]]; then
            jvl_error "$(jvl_text 'TCP/22 is reserved for SSH.' 'TCP/22 зарезервирован для SSH.')"
            continue
        fi
        if [[ "$caddy_enabled" == yes && ( "$value" == 80 || "$value" == 443 ) ]]; then
            jvl_error "$(jvl_text "TCP/${value} is required by Caddy for the site and certificate." "TCP/${value} нужен Caddy для сайта и сертификата.")"
            continue
        fi
        if ! jvl_tcp_port_free "$value"; then
            jvl_error "$(jvl_text "TCP/${value} is already in use." "TCP/${value} уже занят.")"
            continue
        fi

        printf '%s' "$value"
        return 0
    done
}
