#!/usr/bin/env bash

JVL_LANGUAGE_FILE='/etc/jvl/language'
JVL_LANG='en'

jvl_text() {
    [[ "$JVL_LANG" == ru ]] && printf '%s' "$2" || printf '%s' "$1"
}

jvl_save_language() {
    local language="$1" temporary
    [[ "$language" == en || "$language" == ru ]] || return 1
    JVL_LANG="$language"
    if [[ "$(id -u)" -eq 0 ]]; then
        install -d -m 0700 "$(dirname "$JVL_LANGUAGE_FILE")"
        temporary="$(mktemp /tmp/jvl-language.XXXXXX)"
        printf '%s\n' "$language" >"$temporary"
        install -m 0600 "$temporary" "$JVL_LANGUAGE_FILE"
        rm -f -- "$temporary"
    fi
}

jvl_choose_language() {
    local choice
    jvl_header 'Jvl Installer — Select language / Выберите язык'
    jvl_menu_item 1 '🇬🇧' 'English (default)'
    jvl_menu_item 2 '🇷🇺' 'Русский'
    printf '\n  Choice / Выбор [1]: '
    read -r choice || choice=''
    case "$choice" in 2|ru|RU) jvl_save_language ru ;; *) jvl_save_language en ;; esac
}

jvl_i18n_init() {
    local saved=''
    if [[ -n "${JVL_LANGUAGE:-}" ]]; then
        saved="${JVL_LANGUAGE,,}"
    elif [[ -r "$JVL_LANGUAGE_FILE" ]]; then
        read -r saved <"$JVL_LANGUAGE_FILE" || true
    fi
    if [[ "$saved" == en || "$saved" == ru ]]; then
        JVL_LANG="$saved"
    elif [[ -t 0 ]]; then
        jvl_choose_language
    else
        jvl_save_language en
    fi
}

jvl_disclaimer_text() {
    jvl_text \
"Jvl installs an ordinary proxy/VPN server (VLESS, XHTTP, Hysteria2) on your
own VPS -- technical infrastructure for secure remote access to your own
resources (a server, NAS, work systems) and for reaching foreign services
that restrict access by geography on their own end. Jvl is not intended,
and is not supported, for accessing information resources that are
restricted under the law of the country you are in.

Jvl is an open-source installer that you run and fully control on your own
server. The author does not host, operate, or administer any VPN
infrastructure, has no access to traffic passing through a server you
install it on, and does not provide a communications service.
Responsibility for what resources are accessed through the installed
server, and for what purpose, rests entirely with you -- including
compliance with the laws of your own jurisdiction.

The software is provided \"as is\", without warranty of any kind." \
"Jvl устанавливает на вашем собственном VPS обычный прокси/VPN-сервер (VLESS,
XHTTP, Hysteria2) -- техническую инфраструктуру для защищённого удалённого
доступа к вашим собственным ресурсам (сервер, NAS, рабочие системы) и для
подключения к зарубежным сервисам, которые сами ограничивают доступ по
географии. Jvl не предназначен и не поддерживается для получения доступа к
информационным ресурсам, ограниченным на территории страны, в которой вы
находитесь, в соответствии с её законодательством.

Jvl -- это открытый установщик, который вы запускаете и полностью
контролируете на собственном сервере. Автор не размещает, не эксплуатирует
и не администрирует какую-либо VPN-инфраструктуру, не имеет доступа к
трафику, проходящему через установленный вами сервер, и не оказывает услуг
связи. Ответственность за то, какие ресурсы и в каких целях используются
через установленный сервер, полностью лежит на вас -- включая соблюдение
законодательства страны, в которой вы находитесь.

ПО предоставляется «как есть», без каких-либо гарантий."
}

# Interactive gate: shown before every install, no persistence — accepting
# once does not skip it next time. Callers must check the return status
# (e.g. `jvl_show_disclaimer || return 1`) — declining just cancels the
# caller, it does not exit the process.
jvl_show_disclaimer() {
    local choice
    jvl_header "$(jvl_text 'Purpose & disclaimer' 'Назначение и отказ от ответственности')"
    printf '%s\n\n' "$(jvl_disclaimer_text)"
    jvl_menu_item 1 '✅' "$(jvl_text 'I accept -- lawful use only, responsibility is mine' 'Принимаю -- использую только в законных целях, ответственность беру на себя')"
    jvl_menu_item 2 '🚫' "$(jvl_text 'I decline' 'Отказываюсь')"
    printf '\n'
    choice="$(jvl_read_choice "$(jvl_text 'Your choice' 'Ваш выбор')" 1 2)" || return 1
    if [[ "$choice" != 1 ]]; then
        jvl_info "$(jvl_text 'Installation cancelled: the disclaimer was not accepted.' 'Установка отменена: дисклеймер не принят.')"
        return 1
    fi
    jvl_press_enter
}

jvl_language_menu() {
    local choice
    jvl_header "$(jvl_text 'Language' 'Язык')"
    jvl_menu_item 1 '🇬🇧' 'English'
    jvl_menu_item 2 '🇷🇺' 'Русский'
    jvl_menu_item 0 '🔙' "$(jvl_text 'Back' 'Назад')"
    printf '\n  %s [0-2]: ' "$(jvl_text 'Select language' 'Выберите язык')"
    read -r choice || return 0
    case "$choice" in 1) jvl_save_language en ;; 2) jvl_save_language ru ;; *) return 0 ;; esac
    printf '  ✓ %s\n' "$(jvl_text 'Language changed to English.' 'Язык изменён на русский.')"
}
