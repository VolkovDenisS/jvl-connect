#!/usr/bin/env bash

jvl_require_owned_install() {
    [[ "$(id -u)" -eq 0 ]] || { jvl_error "$(jvl_text 'Removal requires root.' 'Удаление требует root.')"; return 1; }
    [[ -f /var/lib/jvl/credentials.json ]] || {
        jvl_error "$(jvl_text 'Jvl state was not found; refusing to remove an unmanaged installation.' 'Jvl state не найден; чужую установку удалять отказано.')"
        return 1
    }
}

jvl_remove_xui() {
    jvl_require_owned_install || return 1
    systemctl disable --now jvl-xui-cert-reload.path >/dev/null 2>&1 || true
    systemctl disable --now x-ui.service >/dev/null 2>&1 || true
    rm -f -- /usr/bin/x-ui /etc/systemd/system/x-ui.service \
        /etc/systemd/system/jvl-xui-cert-reload.service \
        /etc/systemd/system/jvl-xui-cert-reload.path
    if [[ "$JVL_XUI_DIR" == /usr/local/x-ui ]]; then
        rm -rf -- /usr/local/x-ui
    fi
    if [[ -d /etc/x-ui ]]; then
        rm -rf -- /etc/x-ui
    fi
    systemctl daemon-reload
    jvl_ok "$(jvl_text '3X-UI and its database were removed.' '3X-UI и его база удалены.')"
}

jvl_remove_site() {
    local installed_by_jvl=no
    jvl_require_owned_install || return 1
    installed_by_jvl="$(python3 -c 'import json; print(json.load(open("/var/lib/jvl/credentials.json")).get("caddy_installed_by_jvl", "no"))' 2>/dev/null || printf no)"

    systemctl stop caddy.service >/dev/null 2>&1 || true
    if [[ -f /var/lib/jvl/backups/Caddyfile.before-jvl ]]; then
        install -m 0644 /var/lib/jvl/backups/Caddyfile.before-jvl /etc/caddy/Caddyfile
        caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null
        systemctl enable --now caddy.service >/dev/null
        jvl_ok "$(jvl_text 'Previous Caddy configuration restored.' 'Предыдущая конфигурация Caddy восстановлена.')"
    elif [[ -f /etc/caddy/Caddyfile ]] && grep -Fq '# Managed by Jvl' /etc/caddy/Caddyfile; then
        rm -f -- /etc/caddy/Caddyfile
        systemctl disable caddy.service >/dev/null 2>&1 || true
    else
        jvl_warn "$(jvl_text 'Caddyfile has no Jvl marker; leaving it unchanged.' 'Caddyfile не имеет маркера Jvl; файл оставлен без изменений.')"
    fi

    if [[ -f /var/www/jvl/.jvl-owned ]]; then
        if [[ "$JVL_SITE_DIR" == /var/www/jvl ]]; then
            rm -rf -- /var/www/jvl
        fi
    else
        jvl_warn "$(jvl_text 'Jvl site marker was not found; preserving the site directory.' 'Маркер сайта Jvl не найден; каталог сайта сохранён.')"
    fi

    if [[ "$installed_by_jvl" == yes ]]; then
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 remove -y -qq caddy || true
    fi
    jvl_ok "$(jvl_text 'Managed site and Caddy configuration removed.' 'Управляемый сайт и конфигурация Caddy удалены.')"
}

jvl_remove_command() {
    local command_path='/usr/local/bin/jvl'
    if [[ ! -e "$command_path" ]]; then
        return 0
    fi
    if grep -Fq '# Managed by Jvl' "$command_path" 2>/dev/null; then
        rm -f -- "$command_path"
        jvl_ok "$(jvl_text "The 'jvl' command was removed." "Команда 'jvl' удалена.")"
    else
        jvl_warn "$(jvl_text "${command_path} is not managed by Jvl; preserving it." "${command_path} не принадлежит Jvl; файл сохранён.")"
    fi
}

jvl_owned_install_present() {
    [[ -f /var/lib/jvl/credentials.json ]]
}

jvl_reinstall_cleanup() {
    local -a step_labels=(
        "$(jvl_text 'Removing 3X-UI' 'Удаление 3X-UI')"
        "$(jvl_text 'Removing site and Caddy config' 'Удаление сайта и конфигурации Caddy')"
    )
    if ! jvl_run_step 1 2 "${step_labels[0]}" jvl_remove_xui \
        || ! jvl_run_step 2 2 "${step_labels[1]}" jvl_remove_site; then
        jvl_error "$(jvl_text 'Failed to remove the existing installation.' 'Не удалось удалить существующую установку.')"
        return 1
    fi
    if [[ "$JVL_STATE_DIR" == /var/lib/jvl ]]; then
        # /etc/jvl only ever holds the language preference (lib/i18n.sh), a
        # machine-level setting independent of any given install — never wipe it here.
        rm -rf -- /var/lib/jvl
    fi
    jvl_ok "$(jvl_text 'Previous Jvl components were removed.' 'Предыдущие компоненты Jvl удалены.')"
}

jvl_remove_menu() {
    local choice action
    jvl_header "$(jvl_text 'Remove Jvl' 'Удаление Jvl')"
    jvl_menu_item 1 '🗑️' "$(jvl_text 'Remove 3X-UI only' 'Удалить только 3X-UI')"
    jvl_menu_item 2 '🧹' "$(jvl_text 'Remove site and Caddy' 'Удалить сайт и Caddy')"
    jvl_menu_item 3 '💥' "$(jvl_text 'Remove all Jvl components' 'Удалить все компоненты Jvl')"
    jvl_menu_item 0 '🔙' "$(jvl_text 'Back' 'Назад')"
    printf '\n'

    choice="$(jvl_read_choice "$(jvl_text 'What to remove' 'Что удалить')" 0 3)" || return 1
    case "$choice" in
        1) action="$(jvl_text '3X-UI and Jvl inbound profiles' '3X-UI и созданные Jvl inbound-профили')" ;;
        2) action="$(jvl_text 'managed Jvl site and Caddy configuration' 'управляемый Jvl сайт и Caddy-конфигурацию')" ;;
        3) action="$(jvl_text 'all managed Jvl components' 'все управляемые компоненты Jvl')" ;;
        0) return 0 ;;
    esac

    if [[ "$choice" == 3 ]]; then
        jvl_warn "$(jvl_text 'This will permanently remove:' 'Это необратимо удалит:')"
        printf '    - %s\n' "$(jvl_text '3X-UI and its client database' '3X-UI и его базу клиентов')"
        printf '    - %s\n' "$(jvl_text 'the Caddy site and TLS certificates' 'сайт Caddy и TLS-сертификаты')"
        printf '    - %s\n' "$(jvl_text 'the jvl-user subscription (clients must be re-added)' 'подписку jvl-user (клиентам нужно будет добавить её заново)')"
        printf '    - %s\n\n' "$(jvl_text "the 'jvl' command" "команду 'jvl'")"
    else
        jvl_info "$(jvl_text "Will remove: ${action}." "Будет удалено: ${action}.")"
    fi
    if ! jvl_confirm "$(jvl_text 'Confirm removal?' 'Подтвердить удаление?')"; then
        jvl_info "$(jvl_text 'Removal cancelled.' 'Удаление отменено.')"
        return 0
    fi

    case "$choice" in
        1)
            jvl_run_step 1 1 "$(jvl_text 'Removing 3X-UI' 'Удаление 3X-UI')" jvl_remove_xui
            ;;
        2)
            jvl_run_step 1 1 "$(jvl_text 'Removing site and Caddy config' 'Удаление сайта и конфигурации Caddy')" jvl_remove_site
            ;;
        3)
            local -a step_labels=(
                "$(jvl_text 'Removing 3X-UI' 'Удаление 3X-UI')"
                "$(jvl_text 'Removing site and Caddy config' 'Удаление сайта и конфигурации Caddy')"
            )
            if jvl_run_step 1 2 "${step_labels[0]}" jvl_remove_xui \
                && jvl_run_step 2 2 "${step_labels[1]}" jvl_remove_site; then
                if [[ "$JVL_STATE_DIR" == /var/lib/jvl ]]; then
                    # /etc/jvl only ever holds the language preference (lib/i18n.sh), a
                    # machine-level setting independent of any given install — never wipe it here.
                    rm -rf -- /var/lib/jvl
                fi
                jvl_remove_command
                jvl_ok "$(jvl_text 'All Jvl components were removed.' 'Все компоненты Jvl удалены.')"
            else
                jvl_error "$(jvl_text 'Removal failed; some components may remain.' 'Удаление не завершилось; часть компонентов может остаться.')"
            fi
            ;;
    esac
    jvl_press_enter
}
