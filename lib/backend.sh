#!/usr/bin/env bash

JVL_STATE_DIR='/var/lib/jvl'
JVL_CONFIG_DIR='/etc/jvl'
JVL_SITE_DIR='/var/www/jvl'
JVL_XUI_DIR='/usr/local/x-ui'
JVL_XUI_SERVICE='/etc/systemd/system/x-ui.service'
JVL_CERT_RELOAD_SERVICE='/etc/systemd/system/jvl-xui-cert-reload.service'
JVL_CERT_RELOAD_PATH='/etc/systemd/system/jvl-xui-cert-reload.path'
JVL_CADDY_FILE='/etc/caddy/Caddyfile'
JVL_CADDY_BACKUP=''
JVL_CADDY_HAD_CONFIG=no
JVL_CADDY_INSTALLED_BY_JVL=no
JVL_INSTALLED_XUI=no
JVL_CLIENT_EMAIL='jvl-user'
JVL_SUB_TITLE='Jvl Connect'
JVL_STATE_PREEXISTED=no
JVL_CONFIG_PREEXISTED=no

jvl_random_alnum() {
    local length="$1" value
    value="$(openssl rand -hex 64)" || return 1
    printf '%s' "${value:0:length}"
}

jvl_install_xui() {
    local tmp archive actual_sha
    # shellcheck source=manifest/artifacts.env
    source "${JVL_ROOT}/manifest/artifacts.env"

    [[ ! -e "$JVL_XUI_DIR" ]] || {
        jvl_error "$(jvl_text "${JVL_XUI_DIR} already exists; automatic overwrite is disabled." "${JVL_XUI_DIR} уже существует; автоматическая перезапись запрещена.")"
        return 1
    }

    tmp="$(mktemp -d /tmp/jvl-xui.XXXXXX)"
    archive="${tmp}/x-ui.tar.gz"
    jvl_info "$(jvl_text "Downloading 3X-UI ${JVL_XUI_VERSION}..." "Скачиваю 3X-UI ${JVL_XUI_VERSION}...")"
    curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 15 --max-time 600 --retry 2 \
        "$JVL_XUI_AMD64_URL" -o "$archive" || return 1
    actual_sha="$(sha256sum "$archive" | awk '{print $1}')"
    [[ "$actual_sha" == "$JVL_XUI_AMD64_SHA256" ]] || {
        jvl_error "$(jvl_text '3X-UI archive SHA-256 does not match the manifest.' 'SHA-256 архива 3X-UI не совпал с manifest.')"
        return 1
    }
    [[ "$(stat -c %s "$archive")" == "$JVL_XUI_AMD64_SIZE" ]] || {
        jvl_error "$(jvl_text '3X-UI archive size does not match the manifest.' 'Размер архива 3X-UI не совпал с manifest.')"
        return 1
    }
    gzip -t "$archive" || return 1
    tar -xzf "$archive" -C "$tmp" || return 1
    [[ -x "${tmp}/x-ui/x-ui" && -f "${tmp}/x-ui/x-ui.service.debian" ]] || {
        jvl_error "$(jvl_text 'Required files are missing from the 3X-UI archive.' 'В архиве 3X-UI отсутствуют обязательные файлы.')"
        return 1
    }

    install -d -m 0755 /usr/local || return 1
    mv "${tmp}/x-ui" "$JVL_XUI_DIR" || return 1
    JVL_INSTALLED_XUI=yes
    chmod 0755 "${JVL_XUI_DIR}/x-ui" "${JVL_XUI_DIR}/x-ui.sh"
    find "${JVL_XUI_DIR}/bin" -maxdepth 1 -type f -name '*linux*' -exec chmod 0755 {} +
    install -m 0755 "${JVL_XUI_DIR}/x-ui.sh" /usr/bin/x-ui
    install -m 0644 "${JVL_XUI_DIR}/x-ui.service.debian" "$JVL_XUI_SERVICE"
    rm -rf -- "$tmp"

    "${JVL_XUI_DIR}/x-ui" setting \
        -username "$JVL_PANEL_USER" \
        -password "$JVL_PANEL_PASS" \
        -port "$JVL_PANEL_PORT" \
        -webBasePath "$JVL_PANEL_PATH" \
        -listenIP 127.0.0.1 >/dev/null || return 1

    systemctl daemon-reload || return 1
    systemctl enable --now x-ui.service >/dev/null || return 1
    for _ in {1..30}; do
        systemctl is-active --quiet x-ui && curl -fsS --max-time 2 \
            "http://127.0.0.1:${JVL_PANEL_PORT}${JVL_PANEL_PATH}/csrf-token" >/dev/null 2>&1 && break
        sleep 1
    done
    systemctl is-active --quiet x-ui || {
        jvl_error "$(jvl_text 'The x-ui service failed to start.' 'Сервис x-ui не запустился.')"
        return 1
    }
    jvl_ok "$(jvl_text '3X-UI is installed and listening on loopback.' '3X-UI установлен и запущен на loopback.')"
}

jvl_deploy_random_site() {
    local record name repo commit site_subdir license tmp head size_kb
    # shellcheck source=manifest/templates.env
    source "${JVL_ROOT}/manifest/templates.env"
    record="$(printf '%s\n' "${JVL_SITE_TEMPLATES[@]}" | shuf -n 1)"
    IFS='|' read -r name repo commit site_subdir license <<<"$record"

    if ! command -v git >/dev/null 2>&1; then
        apt-get -o DPkg::Lock::Timeout=180 update -qq || return 1
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq git || return 1
    fi
    tmp="$(mktemp -d /tmp/jvl-site.XXXXXX)"
    git -C "$tmp" init -q || { rm -rf -- "$tmp"; return 1; }
    git -C "$tmp" remote add origin "$repo" || { rm -rf -- "$tmp"; return 1; }
    git -C "$tmp" fetch -q --depth=1 origin "$commit" || { rm -rf -- "$tmp"; return 1; }
    git -C "$tmp" checkout -q --detach FETCH_HEAD || { rm -rf -- "$tmp"; return 1; }
    head="$(git -C "$tmp" rev-parse HEAD)"
    [[ "$head" == "$commit" && -f "${tmp}/${site_subdir}/index.html" ]] || { rm -rf -- "$tmp"; return 1; }
    [[ -z "$(find "${tmp}/${site_subdir}" -type l -print -quit)" ]] || {
        jvl_error "$(jvl_text 'The template contains symbolic links; installation rejected.' 'Шаблон содержит символические ссылки; установка отклонена.')"
        rm -rf -- "$tmp"
        return 1
    }
    size_kb="$(du -sk "${tmp}/${site_subdir}" | awk '{print $1}')"
    (( size_kb <= 51200 )) || {
        jvl_error "$(jvl_text 'The site template exceeds 50 MiB.' 'Шаблон сайта превышает 50 MiB.')"
        rm -rf -- "$tmp"
        return 1
    }

    if [[ -d "$JVL_SITE_DIR" ]]; then
        [[ -f "$JVL_SITE_DIR/.jvl-owned" ]] || {
            jvl_error "$(jvl_text "${JVL_SITE_DIR} exists without a Jvl marker; overwrite is disabled." "${JVL_SITE_DIR} существует без маркера Jvl; перезапись запрещена.")"
            rm -rf -- "$tmp"
            return 1
        }
        if [[ "$JVL_SITE_DIR" == /var/www/jvl ]]; then
            rm -rf -- "$JVL_SITE_DIR"
        fi
    fi
    # Some distro images ship /var/www missing entirely, others with restrictive
    # (e.g. 0700) permissions; Caddy runs as an unprivileged user and needs to
    # traverse every ancestor directory to reach the site, not just JVL_SITE_DIR
    # itself. install -d creates it if absent and fixes the mode either way.
    install -d -m 0755 "$(dirname "$JVL_SITE_DIR")" || { rm -rf -- "$tmp"; return 1; }
    install -d -m 0755 "$JVL_SITE_DIR"
    cp -a "${tmp}/${site_subdir}/." "$JVL_SITE_DIR/" || { rm -rf -- "$tmp"; return 1; }
    install -m 0644 "${tmp}/LICENSE" "${JVL_SITE_DIR}/LICENSE.template" || { rm -rf -- "$tmp"; return 1; }
    printf '%s\n%s\n%s\n' "$name" "$repo" "$license" >"${JVL_SITE_DIR}/.jvl-template"
    touch "${JVL_SITE_DIR}/.jvl-owned"
    find "$JVL_SITE_DIR" -type d -exec chmod 0755 {} + || { rm -rf -- "$tmp"; return 1; }
    find "$JVL_SITE_DIR" -type f -exec chmod 0644 {} + || { rm -rf -- "$tmp"; return 1; }
    rm -rf -- "$tmp"
    jvl_ok "$(jvl_text "Random site template installed: ${name} (${license})." "Установлен случайный шаблон сайта: ${name} (${license}).")"
}

jvl_configure_caddy() {
    local domain="$1" site_mode="$2" external_host="$3" ip_mode="$4"
    local reality_share_443="$5" caddy_loopback_port="$6" caddy_tmp
    [[ -n "$domain" ]] || return 0
    if ! command -v caddy >/dev/null 2>&1; then
        jvl_info "$(jvl_text 'Installing Caddy from its official repository...' 'Устанавливаю Caddy из официального репозитория...')"
        if [[ ! -f /etc/apt/sources.list.d/caddy-stable.list ]]; then
            DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq \
                debian-keyring debian-archive-keyring apt-transport-https gnupg || return 1
            curl -fsSL --proto '=https' --tlsv1.2 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' \
                | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg || return 1
            curl -fsSL --proto '=https' --tlsv1.2 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' \
                -o /etc/apt/sources.list.d/caddy-stable.list || return 1
            # apt runs as the unprivileged _apt user; both files need to stay world-readable.
            chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg /etc/apt/sources.list.d/caddy-stable.list
        fi
        apt-get -o DPkg::Lock::Timeout=180 update -qq || return 1
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq caddy || return 1
        JVL_CADDY_INSTALLED_BY_JVL=yes
    fi

    install -d -m 0755 /etc/caddy "$JVL_STATE_DIR/backups"
    JVL_CADDY_BACKUP="${JVL_STATE_DIR}/backups/Caddyfile.before-jvl"
    if [[ -s "$JVL_CADDY_FILE" ]]; then
        JVL_CADDY_HAD_CONFIG=yes
        cp -a "$JVL_CADDY_FILE" "$JVL_CADDY_BACKUP"
    fi
    if [[ "$site_mode" != external-proxy ]]; then
        jvl_deploy_random_site || return 1
    fi
    caddy_tmp="$(mktemp /tmp/jvl-caddy.XXXXXX)"

    {
        printf '# Managed by Jvl\n'
        printf '{\n'
        # Browsers and many TLS clients omit SNI for a bare IP address; without
        # default_sni, Caddy has nothing to match the connection policy against
        # and refuses the handshake even though it holds a valid certificate.
        [[ "$ip_mode" == yes ]] && printf '    default_sni %s\n' "$domain"
        printf '    servers {\n        protocols h1 h2\n    }\n}\n\n'
        if [[ "$reality_share_443" == yes ]]; then
            # Reality owns the public :443; Caddy only needs a public :80 for
            # the HTTP-01 challenge and the http->https redirect, and serves
            # the real site+panel on loopback where Reality's dest forwards
            # any connection that isn't a real Reality client.
            printf 'http://%s {\n' "$domain"
            printf '    redir https://%s{uri} permanent\n' "$domain"
            printf '}\n\n'
            printf '%s:%s {\n' "$domain" "$caddy_loopback_port"
            printf '    bind 127.0.0.1\n'
            printf '    tls {\n'
            printf '        issuer acme {\n'
            printf '            disable_tlsalpn_challenge\n'
            printf '        }\n'
            printf '    }\n'
        else
            printf '%s {\n' "$domain"
            if [[ "$ip_mode" == yes ]]; then
                printf '    tls {\n'
                printf '        issuer acme {\n'
                printf '            profile shortlived\n'
                printf '        }\n'
                printf '    }\n'
            fi
        fi
        printf '    encode zstd gzip\n'
        printf '    handle %s* {\n' "$JVL_PANEL_PATH"
        printf '        reverse_proxy 127.0.0.1:%s\n' "$JVL_PANEL_PORT"
        printf '    }\n'
        if [[ "$site_mode" == external-proxy && -n "$external_host" ]]; then
            printf '    handle {\n'
            printf '        reverse_proxy https://%s {\n' "$external_host"
            printf '            header_up Host %s\n' "$external_host"
            printf '        }\n'
            printf '    }\n'
        else
            printf '    handle {\n'
            printf '        root * %s\n' "$JVL_SITE_DIR"
            printf '        file_server\n'
            printf '    }\n'
        fi
        printf '}\n'
    } >"$caddy_tmp"

    caddy fmt --overwrite "$caddy_tmp" >/dev/null 2>&1 || return 1
    caddy validate --config "$caddy_tmp" --adapter caddyfile >/dev/null 2>&1 || return 1
    install -m 0644 "$caddy_tmp" "$JVL_CADDY_FILE" || return 1
    rm -f -- "$caddy_tmp"
    systemctl enable caddy.service >/dev/null
    systemctl restart caddy.service || return 1
    local site_ready=no probe_port probe_url
    if [[ "$reality_share_443" == yes ]]; then
        probe_port="$caddy_loopback_port"
    else
        probe_port=443
    fi
    probe_url="https://${domain}:${probe_port}/"
    for _ in {1..60}; do
        # --resolve keeps the connection on loopback while still sending the
        # real domain as SNI, so Caddy's connection policy matches correctly.
        if curl -kfsS --resolve "${domain}:${probe_port}:127.0.0.1" --max-time 2 "$probe_url" >/dev/null 2>&1; then
            site_ready=yes
            break
        fi
        sleep 1
    done
    systemctl is-active --quiet caddy || {
        jvl_error "$(jvl_text 'Caddy failed to start.' 'Caddy не запустился.')"
        return 1
    }
    [[ "$site_ready" == yes ]] || {
        jvl_error "$(jvl_text "HTTPS site ${domain} did not return a successful response." "HTTPS-сайт ${domain} не вернул успешный ответ.")"
        return 1
    }
    jvl_ok "$(jvl_text "Caddy is serving ${domain}." "Caddy обслуживает ${domain}.")"
}

jvl_install_rollback() {
    jvl_warn "$(jvl_text 'Installation failed; rolling back components created by Jvl.' 'Установка прервана; откатываю созданные Jvl компоненты.')"
    if [[ "$JVL_CADDY_HAD_CONFIG" == yes && -f "$JVL_CADDY_BACKUP" ]]; then
        install -m 0644 "$JVL_CADDY_BACKUP" "$JVL_CADDY_FILE"
        systemctl restart caddy.service >/dev/null 2>&1 || true
    elif [[ -f "$JVL_CADDY_FILE" ]]; then
        rm -f -- "$JVL_CADDY_FILE"
        systemctl stop caddy.service >/dev/null 2>&1 || true
    fi
    if [[ "$JVL_INSTALLED_XUI" == yes ]]; then
        systemctl disable --now jvl-xui-cert-reload.path >/dev/null 2>&1 || true
        systemctl disable --now x-ui.service >/dev/null 2>&1 || true
        rm -f -- /usr/bin/x-ui "$JVL_XUI_SERVICE"
        rm -f -- "$JVL_CERT_RELOAD_SERVICE" "$JVL_CERT_RELOAD_PATH"
        if [[ "$JVL_XUI_DIR" == /usr/local/x-ui ]]; then
            rm -rf -- "$JVL_XUI_DIR"
        fi
        if [[ -d /etc/x-ui ]]; then
            rm -rf -- /etc/x-ui
        fi
        systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    if [[ -f "$JVL_SITE_DIR/.jvl-owned" && "$JVL_SITE_DIR" == /var/www/jvl ]]; then
        rm -rf -- "$JVL_SITE_DIR"
    fi
    if [[ "$JVL_CADDY_INSTALLED_BY_JVL" == yes ]]; then
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 remove -y -qq caddy || true
    fi
    rm -f -- "$JVL_STATE_DIR/credentials.json"
    if [[ "$JVL_STATE_PREEXISTED" == no && "$JVL_STATE_DIR" == /var/lib/jvl ]]; then
        rm -rf -- "$JVL_STATE_DIR"
    fi
    if [[ "$JVL_CONFIG_PREEXISTED" == no && "$JVL_CONFIG_DIR" == /etc/jvl ]]; then
        rm -rf -- "$JVL_CONFIG_DIR"
    fi
}

jvl_install_cert_reload_watch() {
    local cert="$1" key="$2" service_tmp path_tmp
    service_tmp="$(mktemp /tmp/jvl-cert-service.XXXXXX)"
    path_tmp="$(mktemp /tmp/jvl-cert-path.XXXXXX)"
    {
        printf '[Unit]\nDescription=Restart 3X-UI after subscription certificate renewal\n'
        printf 'After=x-ui.service\n\n[Service]\nType=oneshot\n'
        printf 'ExecStart=/bin/systemctl restart x-ui.service\n'
    } >"$service_tmp"
    {
        printf '[Unit]\nDescription=Watch Jvl subscription certificate\n\n[Path]\n'
        printf 'PathChanged=%s\nPathChanged=%s\n' "$cert" "$key"
        printf 'Unit=jvl-xui-cert-reload.service\n\n[Install]\nWantedBy=multi-user.target\n'
    } >"$path_tmp"
    install -m 0644 "$service_tmp" "$JVL_CERT_RELOAD_SERVICE" || return 1
    install -m 0644 "$path_tmp" "$JVL_CERT_RELOAD_PATH" || return 1
    rm -f -- "$service_tmp" "$path_tmp"
    systemctl daemon-reload || return 1
    systemctl enable --now jvl-xui-cert-reload.path >/dev/null || return 1
}

jvl_find_caddy_cert() {
    local domain="$1" kind="$2" suffix result
    [[ "$kind" == cert ]] && suffix='.crt' || suffix='.key'
    result="$(find /var/lib/caddy/.local/share/caddy/certificates -type f \
        -name "${domain}${suffix}" -print 2>/dev/null | head -n 1)"
    [[ -n "$result" ]] || return 1
    printf '%s' "$result"
}

jvl_xui_login() {
    local base="http://127.0.0.1:${JVL_PANEL_PORT}${JVL_PANEL_PATH}" csrf_json login_json
    JVL_COOKIE_FILE="$(mktemp /tmp/jvl-cookie.XXXXXX)"
    csrf_json="$(curl -fsS -c "$JVL_COOKIE_FILE" -b "$JVL_COOKIE_FILE" "${base}/csrf-token")"
    JVL_CSRF_TOKEN="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["obj"])' <<<"$csrf_json")"
    login_json="$(curl -fsS -c "$JVL_COOKIE_FILE" -b "$JVL_COOKIE_FILE" \
        -H "X-CSRF-Token: ${JVL_CSRF_TOKEN}" \
        --data-urlencode "username=${JVL_PANEL_USER}" \
        --data-urlencode "password=${JVL_PANEL_PASS}" \
        "${base}/login")"
    python3 -c 'import json,sys; assert json.load(sys.stdin).get("success") is True' <<<"$login_json"
}

jvl_post_inbound() {
    local payload="$1" base response
    base="http://127.0.0.1:${JVL_PANEL_PORT}${JVL_PANEL_PATH}"
    response="$(curl -fsS -c "$JVL_COOKIE_FILE" -b "$JVL_COOKIE_FILE" \
        -H "X-CSRF-Token: ${JVL_CSRF_TOKEN}" \
        -H 'Content-Type: application/json' \
        --data-binary "@${payload}" "${base}/panel/api/inbounds/add")"
    python3 -c 'import json,sys; d=json.load(sys.stdin); assert d.get("success") is True, d.get("msg", d); print(d["obj"]["id"])' <<<"$response"
}

jvl_post_shared_client() {
    local inbound_ids="$1" payload base response
    payload="$(mktemp /tmp/jvl-client.XXXXXX)"
    python3 - "$payload" "$JVL_SUB_ID" "$inbound_ids" "$JVL_CLIENT_EMAIL" <<'PY'
import json, sys
path, sub_id, raw_ids, email = sys.argv[1:]
data = {
    "client": {
        "email": email, "subId": sub_id,
        "flow": "xtls-rprx-vision", "limitIp": 0,
        "totalGB": 0, "expiryTime": 0, "enable": True,
        "tgId": 0, "comment": "Jvl", "reset": 0,
    },
    "inboundIds": [int(value) for value in raw_ids.split(",") if value],
}
with open(path, "w", encoding="utf-8") as handle:
    json.dump(data, handle, separators=(",", ":"))
PY
    base="http://127.0.0.1:${JVL_PANEL_PORT}${JVL_PANEL_PATH}"
    response="$(curl -fsS -c "$JVL_COOKIE_FILE" -b "$JVL_COOKIE_FILE" \
        -H "X-CSRF-Token: ${JVL_CSRF_TOKEN}" -H 'Content-Type: application/json' \
        --data-binary "@${payload}" "${base}/panel/api/clients/add")" || return 1
    rm -f -- "$payload"
    python3 -c 'import json,sys; d=json.load(sys.stdin); assert d.get("success") is True, d.get("msg", d)' <<<"$response"
}

jvl_flag_emoji() {
    python3 -c '
import sys
code = sys.argv[1].strip().upper()
if len(code) == 2 and code.isalpha():
    print("".join(chr(127397 + ord(c)) for c in code), end="")
' "$1"
}

# Builds the subscription "Announce" header shown by clients like happ right
# under the subscription title — empty if no country is known.
jvl_build_sub_announce() {
    local country_code="$1" country_name="$2" flag
    [[ -n "$country_code" ]] || return 0
    flag="$(jvl_flag_emoji "$country_code")"
    printf 'Country: %s %s' "$flag" "${country_name:-$country_code}"
}

# Happ/Incy routing-rules JSON: Russian sites and IPs go direct, everything
# else through the VPN. Uses the well-known Loyalsoldier v2ray-rules-dat
# geoip/geosite build (downloaded client-side by Happ/Incy themselves, never
# by Jvl or the VPS) rather than a smaller third party's own curated database,
# so the categories referenced (category-ru, ru) are the standard ones.
jvl_build_ru_direct_routing() {
    python3 -c '
import json
print(json.dumps({
    "Name": "Jvl — RU direct",
    "GlobalProxy": "true",
    "UseChunkFiles": "true",
    "RemoteDns": "1.1.1.1",
    "DomesticDns": "77.88.8.8",
    "RemoteDNSType": "DoH",
    "RemoteDNSDomain": "https://1.1.1.1/dns-query",
    "RemoteDNSIP": "1.1.1.1",
    "DomesticDNSType": "DoH",
    "DomesticDNSDomain": "https://77.88.8.8/dns-query",
    "DomesticDNSIP": "77.88.8.8",
    "Geoipurl": "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat",
    "Geositeurl": "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat",
    "RouteOrder": "block-proxy-direct",
    "DirectSites": ["geosite:category-ru"],
    "DirectIp": ["geoip:private", "geoip:ru"],
    "ProxySites": [],
    "ProxyIp": [],
    "BlockSites": [],
    "BlockIp": [],
    "DomainStrategy": "IPIfNonMatch",
    "FakeDNS": "false",
}, separators=(",", ":")))
'
}

# Happ reads its routing profile straight from the JSON in the "Routing" HTTP
# header. Incy is different: 3X-UI inserts subIncyRoutingRules verbatim as a
# line in the subscription body (see internal/sub/controller.go upstream), so
# for Incy to recognize it, that line must itself be the deeplink Incy expects
# — incy://routing/onadd/<base64 JSON> — not the raw JSON Happ is happy with.
jvl_build_incy_routing_deeplink() {
    local routing_json="$1"
    [[ -n "$routing_json" ]] || return 0
    printf 'incy://routing/onadd/%s' "$(python3 -c 'import sys, base64; print(base64.b64encode(sys.argv[1].encode()).decode())' "$routing_json")"
}

jvl_configure_native_subscription() {
    local domain="$1" sub_announce="$2" routing_rules="$3" cert='' key='' base settings_json payload response
    local incy_routing_rules
    incy_routing_rules="$(jvl_build_incy_routing_deeplink "$routing_rules")"
    for _ in {1..60}; do
        cert="$(jvl_find_caddy_cert "$domain" cert || true)"
        key="$(jvl_find_caddy_cert "$domain" key || true)"
        [[ -n "$cert" && -n "$key" ]] && break
        sleep 1
    done
    [[ -n "$cert" && -n "$key" ]] || {
        jvl_error "$(jvl_text 'Certificate and key for 3X-UI HTTPS subscriptions were not found.' 'Не найдены сертификат и ключ для HTTPS подписок 3X-UI.')"
        return 1
    }

    jvl_xui_login || return 1
    base="http://127.0.0.1:${JVL_PANEL_PORT}${JVL_PANEL_PATH}"
    settings_json="$(curl -fsS -X POST -c "$JVL_COOKIE_FILE" -b "$JVL_COOKIE_FILE" \
        -H "X-CSRF-Token: ${JVL_CSRF_TOKEN}" "${base}/panel/api/setting/all")" || return 1
    payload="$(mktemp /tmp/jvl-settings.XXXXXX)"
    python3 "${JVL_ROOT}/lib/render_settings.py" \
        --domain="$domain" --path="$JVL_SUB_PATH" --cert="$cert" --key="$key" \
        --port=2096 --sub-title="$JVL_SUB_TITLE" --sub-announce="$sub_announce" \
        --routing-rules="$routing_rules" --incy-routing-rules="$incy_routing_rules" \
        <<<"$settings_json" >"$payload" || return 1
    response="$(curl -fsS -c "$JVL_COOKIE_FILE" -b "$JVL_COOKIE_FILE" \
        -H "X-CSRF-Token: ${JVL_CSRF_TOKEN}" -H 'Content-Type: application/json' \
        --data-binary "@${payload}" "${base}/panel/api/setting/update")" || return 1
    python3 -c 'import json,sys; d=json.load(sys.stdin); assert d.get("success") is True, d' \
        <<<"$response" || return 1
    rm -f -- "$payload" "$JVL_COOKIE_FILE"

    systemctl restart x-ui.service || return 1
    jvl_install_cert_reload_watch "$cert" "$key" || return 1
    for _ in {1..30}; do
        if curl -sS --resolve "${domain}:2096:127.0.0.1" --max-time 2 \
            "https://${domain}:2096/${JVL_SUB_PATH#/}/probe-not-found" \
            -o /dev/null 2>/dev/null; then
            jvl_ok "$(jvl_text '3X-UI subscriptions are served directly over HTTPS on TCP/2096.' 'Подписки 3X-UI работают напрямую по HTTPS на TCP/2096.')"
            return 0
        fi
        sleep 1
    done
    jvl_error "$(jvl_text 'The native 3X-UI HTTPS subscription server failed to start.' 'Нативный HTTPS subscription-сервер 3X-UI не запустился.')"
    return 1
}

jvl_configure_inbounds() {
    local profile="$1" domain="$2" target="$3" reality_port="$4" country_code="$5"
    local reality_share_443="$6" caddy_loopback_port="$7"
    local cert='' key='' key_output private_key public_key payload_dir payload inbound_id
    local -a inbound_ids=() reality_extra_args=()

    if [[ "$profile" != vless-reality ]]; then
        for _ in {1..60}; do
            cert="$(jvl_find_caddy_cert "$domain" cert || true)"
            key="$(jvl_find_caddy_cert "$domain" key || true)"
            [[ -n "$cert" && -n "$key" ]] && break
            sleep 1
        done
        [[ -n "$cert" && -n "$key" ]] || {
            jvl_error "$(jvl_text 'Caddy certificate and key for the TLS inbound were not found.' 'Не найдены сертификат и ключ Caddy для TLS inbound.')"
            return 1
        }
    fi

    private_key=''
    public_key=''
    if [[ "$profile" == vless-reality || "$profile" == all ]]; then
        key_output="$("${JVL_XUI_DIR}/bin/xray-linux-amd64" x25519)"
        private_key="$(awk -F': ' '/PrivateKey|Private key/{print $2; exit}' <<<"$key_output")"
        public_key="$(awk -F': ' '/PublicKey|Password/{print $2; exit}' <<<"$key_output")"
        [[ -n "$private_key" && -n "$public_key" ]] || {
            jvl_error "$(jvl_text 'Xray did not return a Reality key pair.' 'Xray не вернул пару ключей Reality.')"
            return 1
        }
    fi

    if [[ "$reality_share_443" == yes ]]; then
        reality_extra_args=(--reality-sni="$domain" --reality-dest="127.0.0.1:${caddy_loopback_port}")
    fi

    payload_dir="$(mktemp -d /tmp/jvl-payloads.XXXXXX)"
    python3 "${JVL_ROOT}/lib/render_inbounds.py" \
        --profile="$profile" --domain="$domain" --target="$target" \
        --reality-port="${reality_port:-0}" --xhttp-port=8444 --hysteria-port=8443 \
        --cert="$cert" --key="$key" --private-key="$private_key" \
        --public-key="$public_key" --country-code="$country_code" \
        "${reality_extra_args[@]}" \
        --out-dir="$payload_dir" || return 1

    jvl_xui_login || return 1
    while IFS= read -r payload; do
        inbound_id="$(jvl_post_inbound "$payload")" || return 1
        [[ "$inbound_id" =~ ^[0-9]+$ ]] || return 1
        inbound_ids+=("$inbound_id")
    done < <(find "$payload_dir" -maxdepth 1 -type f -name '*.payload.json' | sort)
    ((${#inbound_ids[@]} > 0)) || return 1
    jvl_post_shared_client "$(IFS=,; printf '%s' "${inbound_ids[*]}")" || return 1
    rm -f -- "$JVL_COOKIE_FILE"
    rm -rf -- "$payload_dir"
    "${JVL_XUI_DIR}/bin/xray-linux-amd64" run -test \
        -config "${JVL_XUI_DIR}/bin/config.json" >/dev/null || return 1
    systemctl restart x-ui.service || return 1
    for _ in {1..20}; do
        pgrep -f '[x]ray-linux-amd64' >/dev/null && break
        sleep 1
    done
    pgrep -f '[x]ray-linux-amd64' >/dev/null || {
        jvl_error "$(jvl_text 'The panel is running, but the Xray process failed to start.' 'Панель работает, но процесс Xray не запустился.')"
        journalctl -u x-ui -n 20 --no-pager >&2 || true
        return 1
    }
    jvl_ok "$(jvl_text 'Selected inbound profiles were created.' 'Выбранные inbound-профили созданы.')"
}

jvl_install_execute() {
    local profile="$1" domain="$2" target="$3" reality_port="$4" site_mode="$5" country_code="$6"
    local panel_user="$7" panel_pass="$8" ip_mode="${9:-no}" reality_share_443="${10:-no}"
    local caddy_proxy_host="${11:-}" country_name="${12:-}" ru_direct="${13:-no}"
    local external_host='' caddy_loopback_port=0 sub_announce routing_rules=''
    [[ "$(id -u)" -eq 0 ]] || { jvl_error "$(jvl_text 'Installation requires root.' 'Установка требует root.')"; return 1; }
    jvl_preflight "$domain" "$ip_mode" || return 1

    jvl_tcp_port_free 8444 || { jvl_error "$(jvl_text 'TCP/8444 is in use; it is required by VLESS XHTTP.' 'TCP/8444 занят; он нужен VLESS XHTTP.')"; return 1; }
    jvl_tcp_port_free 2096 || { jvl_error "$(jvl_text 'TCP/2096 is in use; it is required by 3X-UI HTTPS subscriptions.' 'TCP/2096 занят; он нужен HTTPS-подпискам 3X-UI.')"; return 1; }
    if [[ "$profile" == hysteria2 || "$profile" == all ]]; then
        [[ -z "$(jvl_port_owner udp 8443)" ]] || {
            jvl_error "$(jvl_text 'UDP/8443 is in use; it is required by Hysteria2.' 'UDP/8443 занят; он нужен Hysteria2.')"
            return 1
        }
    fi
    if [[ "$reality_share_443" == yes ]]; then
        jvl_tcp_port_free 443 || { jvl_error "$(jvl_text 'TCP/443 is in use; it is required by Reality.' 'TCP/443 занят; он нужен Reality.')"; return 1; }
    fi

    [[ -d "$JVL_STATE_DIR" ]] && JVL_STATE_PREEXISTED=yes
    [[ -d "$JVL_CONFIG_DIR" ]] && JVL_CONFIG_PREEXISTED=yes
    install -d -m 0700 "$JVL_STATE_DIR" "$JVL_CONFIG_DIR"
    JVL_PANEL_USER="$panel_user"
    JVL_PANEL_PASS="$panel_pass"
    JVL_PANEL_PORT="$(shuf -i 12000-59000 -n 1)"
    JVL_PANEL_PATH="/$(jvl_random_alnum 20)"
    JVL_SUB_PATH="/$(jvl_random_alnum 24)"
    JVL_SUB_ID="$(jvl_random_alnum 16)"
    [[ "$site_mode" == external-proxy ]] && external_host="$caddy_proxy_host"
    [[ "$reality_share_443" == yes ]] && caddy_loopback_port="$(shuf -i 12000-59000 -n 1)"
    sub_announce="$(jvl_build_sub_announce "$country_code" "$country_name")"
    [[ "$ru_direct" == yes ]] && routing_rules="$(jvl_build_ru_direct_routing)"

    local -a step_labels=(
        "$(jvl_text 'Installing 3X-UI' 'Установка 3X-UI')"
        "$(jvl_text 'Configuring site and Caddy' 'Настройка сайта и Caddy')"
        "$(jvl_text 'Configuring HTTPS subscriptions' 'Настройка HTTPS-подписок')"
        "$(jvl_text 'Creating inbound profiles' 'Создание inbound-профилей')"
    )
    if ! jvl_run_step 1 4 "${step_labels[0]}" jvl_install_xui \
        || ! jvl_run_step 2 4 "${step_labels[1]}" jvl_configure_caddy "$domain" "$site_mode" "$external_host" "$ip_mode" "$reality_share_443" "$caddy_loopback_port" \
        || ! jvl_run_step 3 4 "${step_labels[2]}" jvl_configure_native_subscription "$domain" "$sub_announce" "$routing_rules" \
        || ! jvl_run_step 4 4 "${step_labels[3]}" jvl_configure_inbounds "$profile" "$domain" "$target" "$reality_port" "$country_code" "$reality_share_443" "$caddy_loopback_port"; then
        jvl_install_rollback
        return 1
    fi

    python3 - "$JVL_STATE_DIR/credentials.json" <<PY
import json, os, sys
data = {
  "profile": ${profile@Q}, "domain": ${domain@Q}, "ip_mode": ${ip_mode@Q},
  "panel_url": "https://${domain}${JVL_PANEL_PATH}/",
  "panel_username": ${JVL_PANEL_USER@Q}, "panel_password": ${JVL_PANEL_PASS@Q},
  "reality_target": ${target@Q}, "reality_port": ${reality_port:-0},
  "reality_share_443": ${reality_share_443@Q},
  "country_code": ${country_code@Q}, "ru_direct": ${ru_direct@Q},
  "xhttp_port": 8444, "hysteria2_port": 8443,
  "subscription_url": "https://${domain}:2096${JVL_SUB_PATH}/${JVL_SUB_ID}",
  "caddy_installed_by_jvl": ${JVL_CADDY_INSTALLED_BY_JVL@Q},
  "caddy_had_config": ${JVL_CADDY_HAD_CONFIG@Q}
}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
os.chmod(sys.argv[1], 0o600)
PY
    touch "$JVL_STATE_DIR/.jvl-owned"

    jvl_header "$(jvl_text 'Installation completed' 'Установка завершена')"
    printf '  %-13s https://%s%s/\n' "$(jvl_text 'Panel:' 'Панель:')" "$domain" "$JVL_PANEL_PATH"
    printf '  %-13s %s\n' "$(jvl_text 'Username:' 'Логин:')" "$JVL_PANEL_USER"
    printf '  %-13s %s\n' "$(jvl_text 'Password:' 'Пароль:')" "$JVL_PANEL_PASS"
    printf '  %-13s https://%s:2096%s/%s\n' "$(jvl_text 'Subscription:' 'Подписка:')" "$domain" "$JVL_SUB_PATH" "$JVL_SUB_ID"
    printf '  %-13s %s/credentials.json\n' "$(jvl_text 'Credentials:' 'Данные:')" "$JVL_STATE_DIR"
    printf '\n'
    printf '  %s\n' "$(jvl_text '→ Open the Panel URL in a browser to confirm you can log in.' '→ Откройте Panel URL в браузере, чтобы проверить вход.')"
    printf '  %s\n' "$(jvl_text '→ Paste the Subscription URL into your VPN client (happ, v2rayNG, etc.).' '→ Вставьте Subscription URL в свой VPN-клиент (happ, v2rayNG и т. п.).')"
    if [[ "$ip_mode" == yes ]]; then
        jvl_info "$(jvl_text 'The IP certificate is short-lived (~7 days); Caddy renews it automatically.' 'Сертификат на IP короткоживущий (~7 дней); Caddy обновляет его автоматически.')"
    fi
    if [[ "$reality_share_443" == yes ]]; then
        jvl_info "$(jvl_text 'Reality shares TCP/443 with your site: anyone without the Reality key sees your real site instead.' 'Reality делит TCP/443 с вашим сайтом: у кого нет ключа Reality, тот видит ваш настоящий сайт.')"
    fi
    if [[ "$ru_direct" == yes ]]; then
        jvl_info "$(jvl_text 'Russian sites are routed directly in Happ/Incy; everything else goes through the VPN.' 'Российские сайты в Happ/Incy идут напрямую; всё остальное — через VPN.')"
    fi
    printf '\n'
}

# Re-displays the panel/subscription block from the end of the install, read
# back from credentials.json, for whenever it scrolled off screen.
jvl_show_credentials() {
    local creds="${JVL_STATE_DIR}/credentials.json"
    local panel_url panel_user panel_pass sub_url
    [[ "$(id -u)" -eq 0 ]] || { jvl_error "$(jvl_text 'This requires root.' 'Это требует root.')"; return 1; }
    [[ -f "$creds" ]] || {
        jvl_warn "$(jvl_text 'No Jvl installation was found. Install first.' 'Установка Jvl не найдена. Сначала установите.')"
        return 0
    }
    IFS='|' read -r panel_url panel_user panel_pass sub_url < <(
        python3 -c '
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
print("{}|{}|{}|{}".format(d.get("panel_url", ""), d.get("panel_username", ""), d.get("panel_password", ""), d.get("subscription_url", "")))
' "$creds"
    ) || {
        jvl_error "$(jvl_text 'Failed to read credentials.json.' 'Не удалось прочитать credentials.json.')"
        return 1
    }
    jvl_header "$(jvl_text 'Panel & subscription' 'Панель и подписка')"
    printf '  %-13s %s\n' "$(jvl_text 'Panel:' 'Панель:')" "$panel_url"
    printf '  %-13s %s\n' "$(jvl_text 'Username:' 'Логин:')" "$panel_user"
    printf '  %-13s %s\n' "$(jvl_text 'Password:' 'Пароль:')" "$panel_pass"
    printf '  %-13s %s\n' "$(jvl_text 'Subscription:' 'Подписка:')" "$sub_url"
    printf '  %-13s %s/credentials.json\n' "$(jvl_text 'Credentials:' 'Данные:')" "$JVL_STATE_DIR"
    printf '\n'
}
