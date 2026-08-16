#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

# Fixed until the project moves into git and gets real tag-driven versioning.
JVL_VERSION='1.0.0'

JVL_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/i18n.sh
source "${JVL_ROOT}/lib/i18n.sh"
# shellcheck source=lib/common.sh
source "${JVL_ROOT}/lib/common.sh"
# shellcheck source=lib/install.sh
source "${JVL_ROOT}/lib/install.sh"
# shellcheck source=lib/remove.sh
source "${JVL_ROOT}/lib/remove.sh"
# shellcheck source=lib/tests.sh
source "${JVL_ROOT}/lib/tests.sh"
# shellcheck source=lib/preflight.sh
source "${JVL_ROOT}/lib/preflight.sh"
# shellcheck source=lib/backend.sh
source "${JVL_ROOT}/lib/backend.sh"

jvl_i18n_init

jvl_register_command() {
    local command_path='/usr/local/bin/jvl' temporary
    [[ "$(id -u)" -eq 0 ]] || return 0
    if [[ -e "$command_path" ]] && ! grep -Fq '# Managed by Jvl' "$command_path" 2>/dev/null; then
        jvl_warn "$(jvl_text "${command_path} already exists and is not managed by Jvl; leaving it unchanged." "${command_path} уже существует и не принадлежит Jvl; оставляю без изменений.")"
        return 0
    fi
    temporary="$(mktemp /tmp/jvl-command.XXXXXX)"
    {
        printf '#!/usr/bin/env bash\n'
        printf '# Managed by Jvl\n'
        printf 'exec bash %q "$@"\n' "${JVL_ROOT}/jvl.sh"
    } >"$temporary"
    install -m 0755 "$temporary" "$command_path"
    rm -f -- "$temporary"
}

jvl_register_command

main_menu() {
    local choice
    while true; do
        jvl_header "Jvl Installer"
        printf '  %sv%s%s\n\n' "$JVL_DIM" "$JVL_VERSION" "$JVL_RESET"
        jvl_menu_item 1 '📦' "$(jvl_text 'Install/Reinstall Jvl' 'Установить/переустановить Jvl')"
        jvl_menu_item 2 '🔑' "$(jvl_text 'Panel & subscription info' 'Данные панели и подписки')"
        jvl_menu_item 3 '🗑️' "$(jvl_text 'Remove Jvl' 'Удалить Jvl')"
        jvl_menu_item 4 '🧪' "$(jvl_text 'VPS testing' 'Тестирование VPS')"
        jvl_menu_item 5 '🌐' 'Язык/Language'
        jvl_menu_item 0 '🔙' "$(jvl_text 'Exit' 'Выход')"
        printf '\n'

        choice="$(jvl_read_choice "$(jvl_text 'Select an action' 'Выберите действие')" 0 5)" || return 1
        case "$choice" in
            1) jvl_install_wizard && return 0 || jvl_press_enter ;;
            2) jvl_show_credentials; jvl_press_enter ;;
            3) jvl_remove_menu ;;
            4) jvl_tests_menu ;;
            5) jvl_language_menu; jvl_press_enter ;;
            0) return 0 ;;
        esac
    done
}

case "${1:-}" in
    --version|-v)
        printf 'Jvl v%s\n' "$JVL_VERSION"
        ;;
    --preflight)
        shift
        jvl_preflight "${1:-}"
        ;;
    install)
        shift
        jvl_install_cli "$@"
        ;;
    --help|-h)
        printf '%s\n\n' "$(jvl_text 'Jvl — independent 3X-UI installer for a small VPS.' 'Jvl — независимый установщик 3X-UI для небольшого VPS.')"
        printf '%s\n' "$(jvl_text 'Usage:' 'Использование:')"
        printf '  jvl                   %s\n' "$(jvl_text 'Open the interactive menu (install, remove, test, language)' 'Открыть интерактивное меню (установка, удаление, тесты, язык)')"
        printf '  jvl --preflight HOST  %s\n' "$(jvl_text 'Check DNS/ports/OS without changing anything' 'Проверить DNS/порты/ОС, ничего не меняя')"
        printf '  jvl install [options] %s\n' "$(jvl_text 'Non-interactive install for scripting; see jvl install --help' 'Неинтерактивная установка для автоматизации; см. jvl install --help')"
        printf '  jvl --version          %s\n' "$(jvl_text 'Print the Jvl version' 'Показать версию Jvl')"
        printf '  jvl --help            %s\n\n' "$(jvl_text 'Show this message' 'Показать эту справку')"
        printf '%s\n' "$(jvl_text 'Example:' 'Пример:')"
        printf '  jvl --preflight vpn.example.com\n'
        printf '  jvl install --domain=vpn.example.com --yes\n'
        ;;
    '')
        main_menu
        ;;
    *)
        jvl_error "$(jvl_text "Unknown argument: $1" "Неизвестный аргумент: $1")"
        exit 2
        ;;
esac
