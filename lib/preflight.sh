#!/usr/bin/env bash

jvl_os_supported() {
    local os_id="$1" os_version="$2"
    case "$os_id" in
        ubuntu) [[ "$os_version" == 24.04* || "$os_version" == 26.04* ]] ;;
        debian) [[ "$os_version" == 12* ]] ;;
        *) return 1 ;;
    esac
}

jvl_port_owner() {
    local kind="$1" port="$2"
    if [[ "$kind" == tcp ]]; then
        ss -H -ltnp "sport = :${port}" 2>/dev/null || true
    else
        ss -H -lunp "sport = :${port}" 2>/dev/null || true
    fi
}

jvl_preflight() {
    local domain="${1:-}" is_ip="${2:-no}" os_id='' os_version='' arch public_ip=''
    local failures=0 tcp80 tcp443 udp8443

    jvl_header "$(jvl_text 'Jvl preflight' 'Предварительная проверка Jvl')"

    if [[ "$(id -u)" -eq 0 ]]; then
        jvl_ok "$(jvl_text 'Running as root.' 'Запущено от root.')"
    else
        jvl_error "$(jvl_text 'Installation requires root.' 'Для установки потребуется root.')"
        failures=$((failures + 1))
    fi

    if [[ -r /etc/os-release ]]; then
        # The OS controls this trusted local file; avoid evaluating any other path.
        # shellcheck disable=SC1091
        source /etc/os-release
        os_id="${ID:-}"
        os_version="${VERSION_ID:-}"
    fi
    if jvl_os_supported "$os_id" "$os_version"; then
        jvl_ok "$(jvl_text "Supported OS: ${os_id} ${os_version}." "Поддерживаемая ОС: ${os_id} ${os_version}.")"
    else
        jvl_error "$(jvl_text "Unsupported OS: ${os_id:-unknown} ${os_version:-unknown}." "Неподдерживаемая ОС: ${os_id:-unknown} ${os_version:-unknown}.")"
        failures=$((failures + 1))
    fi

    arch="$(uname -m)"
    if [[ "$arch" == x86_64 || "$arch" == aarch64 ]]; then
        jvl_ok "$(jvl_text "Architecture: ${arch}." "Архитектура: ${arch}.")"
    else
        jvl_error "$(jvl_text "Architecture is not supported yet: ${arch}." "Архитектура пока не поддерживается: ${arch}.")"
        failures=$((failures + 1))
    fi

    if command -v curl >/dev/null 2>&1 && command -v ss >/dev/null 2>&1; then
        jvl_ok "$(jvl_text 'Required tools curl and ss are available.' 'Базовые инструменты curl и ss доступны.')"
    else
        jvl_error "$(jvl_text 'curl and iproute2/ss are required.' 'Нужны curl и iproute2/ss.')"
        failures=$((failures + 1))
    fi

    if (( $(df -Pk / | awk 'NR==2 {print $4}') >= 1048576 )); then
        jvl_ok "$(jvl_text 'At least 1 GiB is free on the root filesystem.' 'Свободно не менее 1 GiB на корневом разделе.')"
    else
        jvl_error "$(jvl_text 'At least 1 GiB of free space is required.' 'Нужно не менее 1 GiB свободного места.')"
        failures=$((failures + 1))
    fi

    tcp80="$(jvl_port_owner tcp 80)"
    tcp443="$(jvl_port_owner tcp 443)"
    udp8443="$(jvl_port_owner udp 8443)"
    [[ -z "$tcp80" ]] && jvl_ok "$(jvl_text 'TCP/80 is available.' 'TCP/80 свободен.')" || jvl_warn "$(jvl_text "TCP/80 is in use: ${tcp80}" "TCP/80 занят: ${tcp80}")"
    [[ -z "$tcp443" ]] && jvl_ok "$(jvl_text 'TCP/443 is available.' 'TCP/443 свободен.')" || jvl_warn "$(jvl_text "TCP/443 is in use: ${tcp443}" "TCP/443 занят: ${tcp443}")"
    [[ -z "$udp8443" ]] && jvl_ok "$(jvl_text 'UDP/8443 is available.' 'UDP/8443 свободен.')" || jvl_warn "$(jvl_text "UDP/8443 is in use: ${udp8443}" "UDP/8443 занят: ${udp8443}")"

    if [[ -n "$domain" && "$is_ip" == yes ]]; then
        jvl_ok "$(jvl_text "Using public IP: ${domain}." "Использую публичный IP: ${domain}.")"
    elif [[ -n "$domain" ]]; then
        domain="$(jvl_normalize_host "$domain")"
        if ! jvl_valid_hostname "$domain"; then
            jvl_error "$(jvl_text "Invalid domain: ${domain}." "Некорректный домен: ${domain}.")"
            failures=$((failures + 1))
        else
            public_ip="$(jvl_public_ipv4 || true)"
            if [[ -n "$public_ip" ]] && jvl_check_owned_domain "$domain"; then
                :
            else
                failures=$((failures + 1))
            fi
        fi
    fi

    if [[ -e /usr/local/x-ui || -e /etc/x-ui ]]; then
        jvl_error "$(jvl_text 'An existing or incomplete 3X-UI installation was found.' 'Обнаружена существующая или незавершённая установка 3X-UI.')"
        failures=$((failures + 1))
    else
        jvl_ok "$(jvl_text 'No existing 3X-UI installation was found.' 'Существующая установка 3X-UI не обнаружена.')"
    fi
    if command -v caddy >/dev/null 2>&1; then
        local caddy_ver
        caddy_ver="$(caddy version 2>/dev/null | awk '{print $1}')"
        jvl_ok "$(jvl_text "Caddy is already installed and will be reused: ${caddy_ver:-unknown}" "Caddy уже установлен и будет переиспользован: ${caddy_ver:-unknown}")"
    else
        jvl_ok "$(jvl_text 'Caddy is not installed; it will be installed fresh.' 'Caddy не установлен; будет установлен заново.')"
    fi
    printf '\n'

    (( failures == 0 ))
}
