#!/usr/bin/env bash

jvl_test_description() {
    case "$1" in
        1) printf '%s|%s|%s' 'IP region' 'https://raw.githubusercontent.com/vernette/ipregion/master/ipregion.sh' '' ;;
        2) printf '%s|%s|%s' 'Censorcheck: geoblock' 'https://raw.githubusercontent.com/vernette/censorcheck/master/censorcheck.sh' '--mode geoblock' ;;
        3) printf '%s|%s|%s' "$(jvl_text 'Censorcheck: DPI for Russia' 'Censorcheck: DPI для РФ')" 'https://raw.githubusercontent.com/vernette/censorcheck/master/censorcheck.sh' '--mode dpi' ;;
        4) printf '%s|%s|%s' "$(jvl_text 'Russian iPerf3 servers' 'Российские iPerf3 серверы')" 'https://raw.githubusercontent.com/itdoginfo/russian-iperf3-servers/main/speedtest.sh' '' ;;
        5) printf '%s|%s|%s' 'YABS IPv4' 'https://raw.githubusercontent.com/masonr/yet-another-bench-script/master/yabs.sh' '-4' ;;
        6) printf '%s|%s|%s' 'IP Check Place' 'https://IP.Check.Place' '-l en' ;;
        7) printf '%s|%s|%s' 'Bench.sh' 'https://raw.githubusercontent.com/teddysun/across/master/bench.sh' '' ;;
        8) printf '%s|%s|%s' 'IPQuality' 'https://Check.Place' '-EI' ;;
        9) printf '%s|%s|%s' 'Sysbench CPU' 'local:sysbench' 'cpu run --threads=1' ;;
        *) return 1 ;;
    esac
}

jvl_run_remote_test() {
    local name="$1" url="$2" args="$3"
    jvl_header "$name"

    (
        local tmp
        local -a argv=()
        tmp="$(mktemp /tmp/jvl-test.XXXXXX)"
        trap 'rm -f -- "$tmp"' EXIT
        if ! curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 15 --max-time 120 "$url" -o "$tmp"; then
            jvl_error "$(jvl_text 'Failed to download the test.' 'Не удалось скачать тест.')"
            exit 1
        fi
        [[ -s "$tmp" ]] || { jvl_error "$(jvl_text 'The source returned an empty file.' 'Источник вернул пустой файл.')"; exit 1; }
        bash -n "$tmp" || { jvl_error "$(jvl_text 'The downloaded file failed bash syntax validation.' 'Загруженный файл не прошёл bash -n.')"; exit 1; }

        # The arguments are maintained by Jvl and converted to an array so the
        # shell never evaluates metacharacters from the registry.
        [[ -z "$args" ]] || read -r -a argv <<<"$args"
        bash "$tmp" "${argv[@]}"
    )
}

jvl_run_local_sysbench() {
    if ! command -v sysbench >/dev/null 2>&1; then
        jvl_info "$(jvl_text 'Installing sysbench...' 'Устанавливаю sysbench...')"
        apt-get -o DPkg::Lock::Timeout=180 update -qq || return 1
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=180 install -y -qq sysbench || return 1
    fi
    sysbench cpu run --threads=1
}

jvl_tests_info() {
    jvl_header "$(jvl_text 'What these tests do' 'Что делают эти тесты')"
    printf '  %s1)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'IP region — checks how streaming services (Netflix, YouTube, ChatGPT...) and GeoIP databases see this VPS'"'"'s location. Good sanity check that your masking country looks legit.' \
        'IP region — проверяет, в какой стране стриминговые сервисы (Netflix, YouTube, ChatGPT и т.п.) и GeoIP-базы видят этот VPS. Полезно свериться, что страна маскировки выглядит правдоподобно.')"
    printf '  %s2)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'Censorcheck: geoblock — checks whether popular sites block this VPS outright based on its country.' \
        'Censorcheck: geoblock — проверяет, не блокируют ли популярные сайты этот VPS просто по стране.')"
    printf '  %s3)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'Censorcheck: DPI for Russian servers — checks whether Russian DPI/censorship systems would block popular sites from this VPS.' \
        'Censorcheck: DPI для серверов РФ — проверяет, заблокировали бы российские DPI-системы популярные сайты с этого VPS.')"
    printf '  %s4)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'Russian iPerf3 servers — measures real bandwidth from this VPS to servers inside Russia.' \
        'Российские iPerf3 серверы — измеряет реальную пропускную способность от этого VPS до серверов внутри России.')"
    printf '  %s5)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'YABS (IPv4) — full VPS benchmark: CPU (Geekbench), disk I/O (fio), and network speed to several international locations (iperf3).' \
        'YABS (IPv4) — полный бенчмарк VPS: CPU (Geekbench), дисковый I/O (fio) и скорость сети до нескольких зарубежных точек (iperf3).')"
    printf '  %s6)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'Blocking by international services — checks whether this VPS'"'"'s IP is flagged or blocked by various international web services.' \
        'Блокировки зарубежными сервисами — проверяет, не помечен или не заблокирован ли IP этого VPS различными зарубежными веб-сервисами.')"
    printf '  %s7)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'VPS details and international speed (bench.sh) — shows CPU/RAM/disk specs and runs speed tests to locations in the US, Europe and Asia.' \
        'Параметры VPS и зарубежная скорость (bench.sh) — показывает характеристики CPU/RAM/диска и гоняет speedtest до точек в США, Европе и Азии.')"
    printf '  %s8)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'IPQuality — checks this VPS'"'"'s IP reputation: fraud score, blacklist status, proxy/VPN detection by third-party services.' \
        'IPQuality — проверяет репутацию IP этого VPS: fraud score, присутствие в блэклистах, детект прокси/VPN сторонними сервисами.')"
    printf '  %s9)%s %s\n' "$JVL_BOLD" "$JVL_RESET" "$(jvl_text \
        'Sysbench CPU, 1 thread — quick local single-thread CPU benchmark, no network involved.' \
        'Sysbench CPU, 1 поток — быстрый локальный однопоточный бенчмарк CPU, без сети.')"
    printf '\n'
    jvl_info "$(jvl_text 'Every test downloads a third-party script over HTTPS, verifies it parses as valid bash, then runs it — nothing is installed permanently except sysbench for test 9.' 'Каждый тест скачивает сторонний скрипт по HTTPS, проверяет, что это корректный bash, и запускает — ничего не устанавливается насовсем, кроме sysbench для теста 9.')"
}

jvl_tests_menu() {
    local choice record name url args
    while true; do
        jvl_header "$(jvl_text 'VPS testing' 'Тестирование VPS')"
        jvl_menu_item 1 '🌍' 'IP region'
        jvl_menu_item 2 '🚫' "$(jvl_text 'Censorcheck: geoblock' 'Censorcheck: геоблок')"
        jvl_menu_item 3 '📡' "$(jvl_text 'Censorcheck: DPI for Russian servers' 'Censorcheck: DPI для серверов РФ')"
        jvl_menu_item 4 '📶' "$(jvl_text 'Russian iPerf3 servers' 'Российские iPerf3 серверы')"
        jvl_menu_item 5 '📊' 'YABS (IPv4)'
        jvl_menu_item 6 '🌐' "$(jvl_text 'Blocking by international services' 'Блокировки зарубежными сервисами')"
        jvl_menu_item 7 '⚡️' "$(jvl_text 'VPS details and international speed' 'Параметры VPS и зарубежная скорость')"
        jvl_menu_item 8 '🛡️' 'IPQuality'
        jvl_menu_item 9 '🖥️' "$(jvl_text 'Sysbench CPU, 1 thread' 'Sysbench CPU, 1 поток')"
        jvl_menu_item 10 'ℹ️' "$(jvl_text 'What do these tests do?' 'Что делают эти тесты?')"
        jvl_menu_item 0 '🔙' "$(jvl_text 'Back' 'Назад')"
        printf '\n'

        choice="$(jvl_read_choice "$(jvl_text 'Test' 'Тест')" 0 10)" || return 1
        [[ "$choice" == 0 ]] && return 0
        if [[ "$choice" == 10 ]]; then
            jvl_tests_info
            jvl_press_enter
            continue
        fi
        record="$(jvl_test_description "$choice")"
        IFS='|' read -r name url args <<<"$record"
        if [[ "$url" == local:sysbench ]]; then
            jvl_run_local_sysbench
        else
            jvl_run_remote_test "$name" "$url" "$args" || jvl_error "$(jvl_text 'The test failed.' 'Тест завершился с ошибкой.')"
        fi
        jvl_press_enter
    done
}
