#!/usr/bin/env bash

# Interactive GeoIP lookup with confirmation. Prints "CODE|Name" (name empty
# when the country came from manual entry instead of detection).
jvl_select_country() {
    local ip cc name
    ip="$(jvl_public_ipv4 2>/dev/null || true)"
    if [[ -n "$ip" ]] && IFS='|' read -r cc name < <(jvl_geoip_country "$ip" 2>/dev/null); then
        if jvl_confirm "$(jvl_text "Detected country: ${name} (${cc}) — use this flag on connections?" "Определена страна: ${name} (${cc}) — использовать этот флаг для подключений?")"; then
            printf '%s|%s' "$cc" "$name"
            return 0
        fi
    else
        jvl_info "$(jvl_text 'Could not auto-detect the VPS country.' 'Не удалось автоматически определить страну VPS.')"
    fi
    printf '%s|' "$(jvl_read_country_code)"
}

# Silent best-effort GeoIP lookup for Easy/CLI installs — no confirmation
# prompt. Prints "CODE|Name", or nothing at all if detection fails.
jvl_easy_country() {
    local ip cc name
    ip="$(jvl_public_ipv4 2>/dev/null || true)"
    if [[ -n "$ip" ]] && IFS='|' read -r cc name < <(jvl_geoip_country "$ip" 2>/dev/null); then
        printf '%s|%s' "$cc" "$name"
    fi
}

jvl_print_reality_target_hint() {
    jvl_info "$(jvl_text \
        'Pick a small, single-server HTTPS site (TLS 1.3, port 443) — not a big CDN like google.com or microsoft.com, they often break Reality. Known to work: deepl.com' \
        'Выберите небольшой сайт на одном сервере (TLS 1.3, порт 443) — не крупный CDN-сайт вроде google.com или microsoft.com, они часто ломают Reality. Точно работает: deepl.com')"
}

jvl_select_panel_credentials() {
    local choice user pass
    {
        jvl_header "$(jvl_text 'Panel credentials' 'Данные для входа в панель')"
        jvl_menu_item 1 '🎲' "$(jvl_text 'Generate automatically (recommended)' 'Сгенерировать автоматически (рекомендуется)')"
        jvl_menu_item 2 '✏️' "$(jvl_text 'Set my own' 'Задать свои')"
        printf '\n'
    } >&2
    choice="$(jvl_read_choice "$(jvl_text 'Panel credentials' 'Данные панели')" 1 2)" || return 1
    if [[ "$choice" == 2 ]]; then
        user="$(jvl_read_panel_username)" || return 1
        pass="$(jvl_read_panel_password)" || return 1
    else
        user='admin'
        pass="$(jvl_random_alnum 24)"
    fi
    printf '%s\n%s\n' "$user" "$pass"
}

# Renders the same installation-plan summary for the easy wizard, the manual
# wizard, and non-interactive CLI installs, so all three stay in sync.
jvl_print_install_plan() {
    local profile="$1" domain="$2" reality_target="$3" reality_port="$4" reality_share_443="$5"
    local site_mode="$6" country_code="$7" panel_user="$8" ip_mode="$9" reality_capable="${10}" ru_direct="${11:-no}"
    local unused mask_label address_label reality_share_label ru_direct_label

    unused="$(jvl_text 'not used' 'не используется')"
    [[ "$site_mode" == random-template ]] && mask_label="$(jvl_text 'random site template' 'случайный шаблон сайта')" || mask_label="$(jvl_text 'external site' 'внешний сайт')"
    if [[ "$ip_mode" == yes ]]; then
        address_label="$(jvl_text 'Public IP:' 'Публичный IP:')"
    else
        address_label="$(jvl_text 'Own domain:' 'Собственный домен:')"
    fi
    jvl_header "$(jvl_text 'Installation plan' 'План установки')"
    printf '  %-21s %s\n' "$(jvl_text 'Profile:' 'Профиль:')" "$profile"
    printf '  %-21s %s\n' "$address_label" "${domain:-$unused}"
    printf '  %-21s %s\n' 'Reality TLS host:' "${reality_target:-$unused}"
    printf '  %-21s %s\n' 'Reality TCP port:' "${reality_port:-$unused}"
    if [[ "$reality_capable" == yes ]]; then
        [[ "$reality_share_443" == yes ]] && reality_share_label="$(jvl_text 'yes — Reality is the site to anyone without the key' 'да — без ключа Reality виден ваш сайт')" \
            || reality_share_label="$(jvl_text 'no — separate port' 'нет — отдельный порт')"
        printf '  %-21s %s\n' "$(jvl_text 'Reality shares 443:' 'Reality делит 443:')" "$reality_share_label"
    fi
    printf '  %-21s %s\n' "$(jvl_text 'Camouflage:' 'Маскировка:')" "$mask_label"
    printf '  %-21s %s\n' "$(jvl_text 'Connection flag:' 'Флаг подключений:')" "${country_code:-$unused}"
    [[ "$ru_direct" == yes ]] && ru_direct_label="$(jvl_text 'yes — Happ/Incy' 'да — Happ/Incy')" || ru_direct_label="$(jvl_text 'no' 'нет')"
    printf '  %-21s %s\n' "$(jvl_text 'Russian sites direct:' 'Российские сайты напрямую:')" "$ru_direct_label"
    printf '  %-21s %s\n' "$(jvl_text 'Panel:' 'Панель:')" "$(jvl_text 'secure URL through Caddy only' 'только защищённый URL через Caddy')"
    printf '  %-21s %s\n' "$(jvl_text 'Panel login:' 'Логин панели:')" "$panel_user"
    printf '  %-21s active\n' "$(jvl_text 'Execution mode:' 'Режим выполнения:')"
    printf '\n'
}

jvl_install_wizard() {
    local mode_choice

    jvl_show_disclaimer || return 1

    if jvl_owned_install_present; then
        jvl_warn "$(jvl_text 'An existing Jvl installation was found.' 'Обнаружена существующая установка Jvl.')"
        jvl_info "$(jvl_text 'Reinstalling generates new keys and credentials; clients already configured with the old subscription will need to be re-added.' 'Переустановка создаёт новые ключи и учётные данные; уже настроенным клиентам нужно будет заново добавить подписку.')"
        if jvl_confirm "$(jvl_text 'Remove it and install again?' 'Удалить её и установить заново?')"; then
            jvl_reinstall_cleanup || return 1
        else
            jvl_info "$(jvl_text 'Installation cancelled.' 'Установка отменена.')"
            return 1
        fi
    fi

    jvl_header "$(jvl_text 'Install method' 'Способ установки')"
    jvl_menu_item 1 '⚡️' "$(jvl_text 'Easy — just your domain, sensible defaults for everything else (recommended)' 'Просто — только домен, разумные значения по умолчанию для всего остального (рекомендуется)')"
    jvl_menu_item 2 '🛠️' "$(jvl_text 'Manual — choose every option yourself' 'Вручную — выбрать каждый параметр самостоятельно')"
    jvl_menu_item 0 '❌' "$(jvl_text 'Cancel' 'Отмена')"
    printf '\n'
    mode_choice="$(jvl_read_choice "$(jvl_text 'Install method' 'Способ установки')" 0 2)" || return 1
    case "$mode_choice" in
        1) jvl_install_wizard_easy ;;
        2) jvl_install_wizard_manual ;;
        0)
            jvl_info "$(jvl_text 'Installation cancelled.' 'Установка отменена.')"
            return 1
            ;;
    esac
}

jvl_install_ru_direct_prompt() {
    jvl_confirm "$(jvl_text \
        'Route Russian sites directly in Happ/Incy, bypassing the VPN (everything else stays proxied)?' \
        'Направлять российские сайты в Happ/Incy напрямую, в обход VPN (всё остальное — как обычно, через VPN)?')" \
        && printf yes || printf no
}

jvl_install_wizard_easy() {
    local profile='all' domain reality_target reality_port=443 reality_share_443=yes
    local site_mode='random-template' ip_mode=no country_code='' country_name='' panel_user='admin' panel_pass caddy_proxy_host='' ru_direct

    jvl_header "$(jvl_text 'Easy installation' 'Простая установка')"
    jvl_info "$(jvl_text 'Installs every profile behind your domain: a random camouflage site, panel and subscription over HTTPS, and Reality sharing TCP/443 with the site for the strongest masking.' 'Устанавливает все профили за вашим доменом: случайный сайт-камуфляж, панель и подписку по HTTPS, и Reality, делящий TCP/443 с сайтом для максимальной маскировки.')"
    printf '\n'
    domain="$(jvl_read_hostname "$(jvl_text 'Your domain' 'Ваш домен')")" || return 1
    # Ask every interactive question before the network calls below (DNS
    # ownership check, GeoIP lookup) — answering into that delay risks the
    # keystroke landing on the wrong prompt.
    ru_direct="$(jvl_install_ru_direct_prompt)"
    jvl_check_owned_domain "$domain" || {
        jvl_warn "$(jvl_text 'Installation plan was not created: fix DNS first.' 'План не создан: сначала исправьте DNS.')"
        return 1
    }
    reality_target="$domain"
    IFS='|' read -r country_code country_name < <(jvl_easy_country) || true
    panel_pass="$(jvl_random_alnum 24)"

    jvl_print_install_plan "$profile" "$domain" "$reality_target" "$reality_port" "$reality_share_443" \
        "$site_mode" "$country_code" "$panel_user" "$ip_mode" yes "$ru_direct"

    if jvl_confirm "$(jvl_text 'Start installation?' 'Начать установку?')"; then
        jvl_install_execute "$profile" "$domain" "$reality_target" "$reality_port" "$site_mode" "$country_code" "$panel_user" "$panel_pass" "$ip_mode" "$reality_share_443" "$caddy_proxy_host" "$country_name" "$ru_direct"
    else
        jvl_info "$(jvl_text 'Installation cancelled.' 'Установка отменена.')"
        return 1
    fi
}

jvl_install_wizard_manual() {
    local profile requires_domain=no requires_reality_target=no
    local domain='' reality_target='' site_mode='none' reality_port='' country_code='' country_name='' ip_mode=no
    local mask_choice panel_user='' panel_pass='' ru_direct
    local profile_choice address_choice caddy_proxy_host='' reality_share_443=no reality_share_choice

    jvl_header "$(jvl_text 'Install Jvl — select profile' 'Установка Jvl — выбор профиля')"
    jvl_menu_item 1 '🎭' 'VLESS + Reality'
    jvl_menu_item 2 '🔒' 'VLESS + XHTTP + TLS'
    jvl_menu_item 3 '🚀' 'Hysteria2'
    jvl_menu_item 4 '🧩' "$(jvl_text 'All profiles' 'Все профили')"
    jvl_menu_item 0 '❌' "$(jvl_text 'Cancel' 'Отмена')"
    printf '\n'

    profile_choice="$(jvl_read_choice "$(jvl_text 'Profile' 'Профиль')" 0 4)" || return 1
    case "$profile_choice" in
        1) profile='vless-reality'; requires_domain=yes; requires_reality_target=yes ;;
        2) profile='vless-xhttp-tls'; requires_domain=yes ;;
        3) profile='hysteria2'; requires_domain=yes ;;
        4) profile='all'; requires_domain=yes; requires_reality_target=yes ;;
        0) return 1 ;;
    esac

    if [[ "$requires_domain" == yes ]]; then
        jvl_header "$(jvl_text 'Server address' 'Адрес сервера')"
        jvl_menu_item 1 '🌐' "$(jvl_text 'My own domain' 'Мой домен')"
        jvl_menu_item 2 '📍' "$(jvl_text "This VPS's public IP (no domain)" 'Публичный IP этого VPS (без домена)')"
        printf '\n'
        address_choice="$(jvl_read_choice "$(jvl_text 'Address type' 'Тип адреса')" 1 2)" || return 1
        case "$address_choice" in
            2)
                ip_mode=yes
                domain="$(jvl_public_ipv4)" || {
                    jvl_error "$(jvl_text 'Could not determine the VPS public IPv4 address.' 'Не удалось определить публичный IPv4 VPS.')"
                    return 1
                }
                ;;
            1)
                domain="$(jvl_read_hostname "$(jvl_text 'Your domain' 'Ваш домен')")"
                jvl_check_owned_domain "$domain" || {
                    jvl_warn "$(jvl_text 'Installation plan was not created: fix DNS first.' 'План не создан: сначала исправьте DNS.')"
                    return 1
                }
                ;;
        esac
    fi

    jvl_header "$(jvl_text 'Camouflage target' 'Под что маскироваться')"
    jvl_menu_item 1 '🏠' "$(jvl_text 'Own site — random MIT template + Caddy' 'Свой сайт — случайный MIT-шаблон + Caddy')"
    jvl_menu_item 2 '🔗' "$(jvl_text 'External site — specify TLS host' 'Внешний сайт — указать TLS-host')"
    jvl_menu_item 0 '❌' "$(jvl_text 'Cancel' 'Отмена')"
    printf '\n'
    mask_choice="$(jvl_read_choice "$(jvl_text 'Camouflage option' 'Вариант маскировки')" 0 2)" || return 1
    [[ "$mask_choice" == 0 ]] && return 1

    if [[ "$mask_choice" == 1 ]]; then
        site_mode='random-template'
    else
        caddy_proxy_host="$(jvl_read_hostname "$(jvl_text 'External site address' 'Адрес внешнего сайта')")"
        site_mode='external-proxy'
    fi

    if [[ "$requires_reality_target" == yes ]]; then
        if [[ "$ip_mode" == yes ]]; then
            # A bare IP can't be a Reality target, and Reality can't share a
            # port with Caddy's own IP certificate either; it always needs a
            # separate external site and its own port in IP mode.
            jvl_print_reality_target_hint
            reality_target="$(jvl_read_hostname "$(jvl_text 'External site for Reality to mask as' 'Внешний сайт, под который маскируется Reality')")"
            reality_port="$(jvl_read_reality_port 8443 yes)"
        else
            jvl_header "$(jvl_text 'Reality port' 'Порт Reality')"
            jvl_menu_item 1 '🥷' "$(jvl_text 'Share TCP/443 with your site (recommended — hardest to detect)' 'Делить TCP/443 с вашим сайтом (рекомендуется — сложнее всего обнаружить)')"
            jvl_menu_item 2 '🔀' "$(jvl_text 'Separate port, mask as a different external site' 'Отдельный порт, маскировка под другой внешний сайт')"
            printf '\n'
            reality_share_choice="$(jvl_read_choice "$(jvl_text 'Reality port option' 'Вариант порта Reality')" 1 2)" || return 1
            if [[ "$reality_share_choice" == 1 ]]; then
                reality_share_443=yes
                reality_target="$domain"
                reality_port=443
            else
                jvl_print_reality_target_hint
                reality_target="$(jvl_read_hostname "$(jvl_text 'External site for Reality to mask as' 'Внешний сайт, под который маскируется Reality')")"
                reality_port="$(jvl_read_reality_port 8443 yes)"
            fi
        fi
    fi

    IFS='|' read -r country_code country_name < <(jvl_select_country) || true
    ru_direct="$(jvl_install_ru_direct_prompt)"

    {
        IFS= read -r panel_user
        IFS= read -r panel_pass
    } < <(jvl_select_panel_credentials) || {
        jvl_warn "$(jvl_text 'Installation plan was not created: panel credentials were not set.' 'План не создан: не заданы данные панели.')"
        return 1
    }

    jvl_print_install_plan "$profile" "$domain" "$reality_target" "$reality_port" "$reality_share_443" \
        "$site_mode" "$country_code" "$panel_user" "$ip_mode" "$requires_reality_target" "$ru_direct"

    if jvl_confirm "$(jvl_text 'Start installation?' 'Начать установку?')"; then
        jvl_install_execute "$profile" "$domain" "$reality_target" "$reality_port" "$site_mode" "$country_code" "$panel_user" "$panel_pass" "$ip_mode" "$reality_share_443" "$caddy_proxy_host" "$country_name" "$ru_direct"
    else
        jvl_info "$(jvl_text 'Installation cancelled.' 'Установка отменена.')"
        return 1
    fi
}

jvl_install_cli_usage() {
    printf '%s\n\n' "$(jvl_text 'Non-interactive install for scripting.' 'Неинтерактивная установка для автоматизации.')"
    printf '%s\n\n' "$(jvl_text 'Usage: jvl install --domain=HOST [options] --yes' 'Использование: jvl install --domain=HOST [опции] --yes')"
    printf '%s\n' "$(jvl_text 'Address (exactly one required):' 'Адрес (обязательно ровно одно):')"
    printf '  --domain=HOST               %s\n' "$(jvl_text 'your domain; DNS must already point here' 'ваш домен; DNS уже должен указывать сюда')"
    printf '  --ip                        %s\n' "$(jvl_text "this VPS's own public IP, no domain" 'публичный IP этого VPS, без домена')"
    printf '\n%s\n' "$(jvl_text 'Options:' 'Опции:')"
    printf '  --profile=X                 %s\n' "$(jvl_text 'vless-reality | vless-xhttp-tls | hysteria2 | all (default: all)' 'vless-reality | vless-xhttp-tls | hysteria2 | all (по умолчанию: all)')"
    printf '  --camouflage=X              %s\n' "$(jvl_text 'template | external (default: template)' 'template | external (по умолчанию: template)')"
    printf '  --external-host=HOST        %s\n' "$(jvl_text 'required with --camouflage=external' 'обязателен с --camouflage=external')"
    printf '  --reality-share-443         %s\n' "$(jvl_text 'Reality shares TCP/443 with the site (default when --domain is used)' 'Reality делит TCP/443 с сайтом (по умолчанию при --domain)')"
    printf '  --no-reality-share-443      %s\n' "$(jvl_text 'Reality on its own port instead' 'Reality на отдельном порту')"
    printf '  --reality-target=HOST       %s\n' "$(jvl_text 'external site Reality masks as; required without sharing 443' 'внешний сайт для маскировки Reality; обязателен без разделения 443')"
    printf '  --reality-port=PORT         %s\n' "$(jvl_text 'default: 8443; ignored when sharing 443' 'по умолчанию: 8443; игнорируется при разделении 443')"
    printf '  --country-code=XX           %s\n' "$(jvl_text 'connection flag; default: auto-detect' 'флаг подключений; по умолчанию: автоопределение')"
    printf '  --panel-user=NAME           %s\n' "$(jvl_text 'default: admin' 'по умолчанию: admin')"
    printf '  --panel-pass=PASSWORD       %s\n' "$(jvl_text 'default: auto-generated' 'по умолчанию: генерируется')"
    printf '  --ru-direct                 %s\n' "$(jvl_text 'route Russian sites directly in Happ/Incy, bypassing the VPN (default: off)' 'российские сайты в Happ/Incy напрямую, в обход VPN (по умолчанию: выкл)')"
    printf '  --force-reinstall           %s\n' "$(jvl_text 'remove an existing Jvl installation first' 'сначала удалить существующую установку Jvl')"
    printf '  --accept-disclaimer         %s\n' "$(jvl_text 'accept the purpose/liability disclaimer (see README); required every time with --yes' 'принять дисклеймер о назначении/ответственности (см. README); обязателен вместе с --yes каждый раз')"
    printf '  --yes                       %s\n' "$(jvl_text 'actually run the install (otherwise: print the plan and exit)' 'реально выполнить установку (иначе — только показать план и выйти)')"
    printf '\n%s\n' "$(jvl_text 'Example:' 'Пример:')"
    printf '  jvl install --domain=vpn.example.com --accept-disclaimer --yes\n'
}

jvl_install_cli() {
    local domain='' ip_mode=no profile='all' camouflage='template' caddy_proxy_host=''
    local reality_share_443='' reality_share_set=no reality_target='' reality_port=''
    local country_code='' country_name='' panel_user='admin' panel_pass='' force_reinstall=no confirmed=no ru_direct=no
    local accept_disclaimer=no
    local site_mode reality_capable=no arg

    for arg in "$@"; do
        case "$arg" in
            --domain=*) domain="${arg#*=}" ;;
            --ip) ip_mode=yes ;;
            --profile=*) profile="${arg#*=}" ;;
            --camouflage=*) camouflage="${arg#*=}" ;;
            --external-host=*) caddy_proxy_host="${arg#*=}" ;;
            --reality-share-443) reality_share_443=yes; reality_share_set=yes ;;
            --no-reality-share-443) reality_share_443=no; reality_share_set=yes ;;
            --accept-disclaimer) accept_disclaimer=yes ;;
            --reality-target=*) reality_target="${arg#*=}" ;;
            --reality-port=*) reality_port="${arg#*=}" ;;
            --country-code=*) country_code="${arg#*=}"; country_code="${country_code^^}" ;;
            --panel-user=*) panel_user="${arg#*=}" ;;
            --panel-pass=*) panel_pass="${arg#*=}" ;;
            --ru-direct) ru_direct=yes ;;
            --force-reinstall) force_reinstall=yes ;;
            --yes) confirmed=yes ;;
            --help|-h) jvl_install_cli_usage; return 0 ;;
            *)
                jvl_error "$(jvl_text "Unknown option: $arg" "Неизвестная опция: $arg")"
                return 2
                ;;
        esac
    done

    if [[ "$ip_mode" == yes && -n "$domain" ]]; then
        jvl_error "$(jvl_text 'Use either --domain or --ip, not both.' 'Используйте либо --domain, либо --ip, не оба сразу.')"
        return 2
    fi
    if [[ "$ip_mode" == no && -z "$domain" ]]; then
        jvl_error "$(jvl_text 'Specify --domain=HOST or --ip.' 'Укажите --domain=HOST или --ip.')"
        return 2
    fi
    if [[ "$ip_mode" == yes ]]; then
        domain="$(jvl_public_ipv4)" || {
            jvl_error "$(jvl_text 'Could not determine the VPS public IPv4 address.' 'Не удалось определить публичный IPv4 VPS.')"
            return 1
        }
    else
        domain="$(jvl_normalize_host "$domain")"
        jvl_valid_hostname "$domain" || {
            jvl_error "$(jvl_text 'Invalid --domain value.' 'Некорректное значение --domain.')"
            return 2
        }
        jvl_check_owned_domain "$domain" || return 1
    fi

    case "$profile" in
        vless-reality|vless-xhttp-tls|hysteria2|all) ;;
        *)
            jvl_error "$(jvl_text "Unknown --profile: $profile" "Неизвестный --profile: $profile")"
            return 2
            ;;
    esac
    [[ "$profile" == vless-reality || "$profile" == all ]] && reality_capable=yes

    case "$camouflage" in
        template) site_mode='random-template' ;;
        external)
            site_mode='external-proxy'
            [[ -n "$caddy_proxy_host" ]] || {
                jvl_error "$(jvl_text '--camouflage=external requires --external-host.' '--camouflage=external требует --external-host.')"
                return 2
            }
            caddy_proxy_host="$(jvl_normalize_host "$caddy_proxy_host")"
            jvl_valid_hostname "$caddy_proxy_host" || {
                jvl_error "$(jvl_text 'Invalid --external-host value.' 'Некорректное значение --external-host.')"
                return 2
            }
            ;;
        *)
            jvl_error "$(jvl_text "Unknown --camouflage: $camouflage" "Неизвестный --camouflage: $camouflage")"
            return 2
            ;;
    esac

    if [[ "$reality_capable" == yes ]]; then
        if [[ "$ip_mode" == yes ]]; then
            if [[ "$reality_share_set" == yes && "$reality_share_443" == yes ]]; then
                jvl_error "$(jvl_text 'Reality cannot share 443 in --ip mode; drop --reality-share-443 and set --reality-target instead.' 'Reality не может делить 443 в режиме --ip; уберите --reality-share-443 и укажите --reality-target.')"
                return 2
            fi
            reality_share_443=no
            [[ -n "$reality_target" ]] || {
                jvl_error "$(jvl_text '--reality-target is required in --ip mode.' '--reality-target обязателен в режиме --ip.')"
                return 2
            }
            reality_target="$(jvl_normalize_host "$reality_target")"
            jvl_valid_hostname "$reality_target" || {
                jvl_error "$(jvl_text 'Invalid --reality-target value.' 'Некорректное значение --reality-target.')"
                return 2
            }
            reality_port="${reality_port:-8443}"
        else
            [[ "$reality_share_set" == yes ]] || reality_share_443=yes
            if [[ "$reality_share_443" == yes ]]; then
                reality_target="$domain"
                reality_port=443
            else
                [[ -n "$reality_target" ]] || {
                    jvl_error "$(jvl_text '--reality-target is required with --no-reality-share-443.' '--reality-target обязателен с --no-reality-share-443.')"
                    return 2
                }
                reality_target="$(jvl_normalize_host "$reality_target")"
                jvl_valid_hostname "$reality_target" || {
                    jvl_error "$(jvl_text 'Invalid --reality-target value.' 'Некорректное значение --reality-target.')"
                    return 2
                }
                reality_port="${reality_port:-8443}"
            fi
        fi
        jvl_valid_port "$reality_port" || {
            jvl_error "$(jvl_text 'Invalid --reality-port value.' 'Некорректное значение --reality-port.')"
            return 2
        }
        [[ "$reality_port" != 22 ]] || {
            jvl_error "$(jvl_text 'TCP/22 is reserved for SSH.' 'TCP/22 зарезервирован для SSH.')"
            return 2
        }
        if [[ "$reality_share_443" == no ]]; then
            jvl_tcp_port_free "$reality_port" || {
                jvl_error "$(jvl_text "TCP/${reality_port} is already in use." "TCP/${reality_port} уже занят.")"
                return 1
            }
        fi
    else
        reality_share_443=no
        reality_target=''
        reality_port=''
    fi

    if [[ -n "$country_code" ]]; then
        [[ "$country_code" =~ ^[A-Z]{2}$ ]] || {
            jvl_error "$(jvl_text 'Invalid --country-code value.' 'Некорректное значение --country-code.')"
            return 2
        }
    else
        IFS='|' read -r country_code country_name < <(jvl_easy_country) || true
    fi

    jvl_valid_panel_username "$panel_user" || {
        jvl_error "$(jvl_text 'Invalid --panel-user value.' 'Некорректное значение --panel-user.')"
        return 2
    }
    if [[ -n "$panel_pass" ]]; then
        (( ${#panel_pass} >= 8 )) || {
            jvl_error "$(jvl_text '--panel-pass must be at least 8 characters.' '--panel-pass должен быть не короче 8 символов.')"
            return 2
        }
    else
        panel_pass="$(jvl_random_alnum 24)"
    fi

    local existing_install=no
    if jvl_owned_install_present; then
        existing_install=yes
        if [[ "$force_reinstall" == no ]]; then
            jvl_error "$(jvl_text 'An existing Jvl installation was found; pass --force-reinstall to replace it.' 'Обнаружена существующая установка Jvl; добавьте --force-reinstall, чтобы заменить её.')"
            return 1
        fi
    fi

    jvl_print_install_plan "$profile" "$domain" "$reality_target" "$reality_port" "$reality_share_443" \
        "$site_mode" "$country_code" "$panel_user" "$ip_mode" "$reality_capable" "$ru_direct"

    if [[ "$confirmed" != yes ]]; then
        jvl_info "$(jvl_text 'Dry run: pass --yes to actually install.' 'Пробный запуск: добавьте --yes, чтобы реально установить.')"
        return 0
    fi

    if [[ "$accept_disclaimer" != yes ]]; then
        jvl_error "$(jvl_text 'Pass --accept-disclaimer to confirm you have read the purpose/liability disclaimer (see README).' 'Добавьте --accept-disclaimer, подтвердив, что прочитали дисклеймер о назначении/ответственности (см. README).')"
        return 1
    fi

    # Only actually touch the existing installation once we're committed to
    # running (--yes), never during a dry-run preview.
    if [[ "$existing_install" == yes ]]; then
        jvl_reinstall_cleanup || return 1
    fi

    jvl_install_execute "$profile" "$domain" "$reality_target" "$reality_port" "$site_mode" "$country_code" "$panel_user" "$panel_pass" "$ip_mode" "$reality_share_443" "$caddy_proxy_host" "$country_name" "$ru_direct"
}
