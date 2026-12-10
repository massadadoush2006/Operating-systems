#!/bin/bash
# OS LAB 4 - Service Monitoring System
report_dir="$HOME/service_reports"
bot_token="${BOT_TOKEN:-}"
chat_id="${CHAT_ID:-}"
declare -A services

# Collect service unit files and their enablement states.
collect_services() {
    local name state preset service_data
    services=()
    service_data=$(systemctl list-unit-files --type=service --no-pager --no-legend) || return 1
    while read -r name state preset; do
        if [[ "$name" == *.service && -n "$state" ]]; then
            services["$name"]="$state"
        fi
    done <<< "$service_data"
    return 0
}

# Count service states and separately query failed units.
classify_services() {
    local state failed_units
    enabled=0; disabled=0; static=0; masked=0
    enabled_runtime=0; other=0; failed=0
    for state in "${services[@]}"; do
        case "$state" in
            enabled) ((++enabled)) ;;
            disabled) ((++disabled)) ;;
            static) ((++static)) ;;
            masked) ((++masked)) ;;
            enabled-runtime) ((++enabled_runtime)) ;;
            *) ((++other)) ;;
        esac
    done
    failed_units=$(systemctl list-units --state=failed --no-pager --no-legend --plain) || return 1
    failed=$(printf '%s\n' "$failed_units" | awk 'NF' | wc -l) || return 1
    return 0
}

# Print service names for one state (or all other states).
print_services() {
    local target_state="$1" name state
    for name in "${!services[@]}"; do
        state="${services[$name]}"
        if [[ "$target_state" == other ]]; then
            case "$state" in
                enabled|disabled|static|masked|enabled-runtime) ;;
                *) printf '%s (%s)\n' "$name" "$state" ;;
            esac
        elif [[ "$state" == "$target_state" ]]; then
            printf '%s\n' "$name"
        fi
    done
    return 0
}

print_summary() {
    echo '===== SERVICE SUMMARY ====='
    echo "Enabled: $enabled"
    echo "Disabled: $disabled"
    echo "Static: $static"
    echo "Masked: $masked"
    echo "Enabled-runtime: $enabled_runtime"
    echo "Other: $other"
    echo "Failed: $failed"
    echo "Total service files: ${#services[@]}"
}

# Retain the two newest report files only.
rotate_reports() {
    local file_list count file
    local -a files=()
    for file in "$report_dir"/services_report_????-??-??_??-??-??.txt; do
        [[ -f "$file" && ! -L "$file" ]] && files+=("$file")
    done
    count=${#files[@]}
    if (( count > 2 )); then
        file_list=$(ls -1t -- "${files[@]}") || return 1
        printf '%s\n' "$file_list" | tail -n +3 | xargs -r -d '\n' rm -- || return 1
        echo 'Old reports removed. Kept the latest 2 reports.'
    fi
    return 0
}

# Send an HTML-formatted Telegram notification.
send_telegram_alert() {
    local timestamp="$1" message
    if [[ -z "$bot_token" || -z "$chat_id" ]]; then
        echo 'Telegram is not configured.'
        return 1
    fi
    message="<b>Service Report</b>
<b>Date:</b> $timestamp
<b>Enabled:</b> $enabled
<b>Disabled:</b> $disabled
<b>Static:</b> $static
<b>Masked:</b> $masked
<b>Enabled-runtime:</b> $enabled_runtime
<b>Other:</b> $other
<b>Failed:</b> $failed
<b>Total:</b> ${#services[@]}"
    if curl -fsS --max-time 20 -X POST \
        "https://api.telegram.org/bot${bot_token}/sendMessage" \
        --data-urlencode "chat_id=$chat_id" \
        --data-urlencode "text=$message" \
        -d 'parse_mode=HTML' > /dev/null; then
        echo 'Telegram notification sent successfully.'
    else
        echo 'Failed to send Telegram notification.'
        return 1
    fi
}

# Generate a timestamped report, rotate old reports, and notify Telegram.
generate_report() {
    local timestamp report_file state
    if [[ ! -d "$report_dir" ]]; then
        mkdir -p "$report_dir" || return 1
        echo 'Report directory created.'
    fi
    collect_services || { echo 'Failed to collect services.'; return 1; }
    classify_services || { echo 'Failed to classify services.'; return 1; }
    timestamp=$(date +'%Y-%m-%d_%H-%M-%S') || return 1
    report_file="$report_dir/services_report_${timestamp}.txt"
    if [[ -e "$report_file" || -L "$report_file" ]]; then
        echo 'A report already exists for this second. Try again.'
        return 1
    fi
    {
        echo '===== SYSTEM SERVICE REPORT ====='
        echo "Date: $timestamp"
        echo
        for state in enabled disabled static masked enabled-runtime other; do
            echo "===== ${state^^} SERVICES ====="
            print_services "$state"
            echo
        done
        print_summary
    } > "$report_file" || return 1
    echo 'Report generated successfully.'
    echo "Report saved to: $report_file"
    rotate_reports || { echo 'Report saved, but rotation failed.'; return 1; }
    send_telegram_alert "$timestamp" || echo 'Report saved locally without Telegram notification.'
}

# Read the latest report summary from disk.
view_latest_report() {
    local latest_report file_list file
    local -a files=()
    for file in "$report_dir"/services_report_????-??-??_??-??-??.txt; do
        [[ -f "$file" && ! -L "$file" ]] && files+=("$file")
    done
    if (( ${#files[@]} == 0 )); then
        echo 'No reports found.'
        return 1
    fi
    file_list=$(ls -1t -- "${files[@]}") || return 1
    latest_report=$(printf '%s\n' "$file_list" | head -n 1)
    echo "Latest report: $latest_report"
    sed -n '/^===== SERVICE SUMMARY =====$/,$p' "$latest_report"
}

main_menu() {
    local option
    local PS3='Choose an option (1-3): '
    echo '===== SERVICE MONITORING MENU ====='
    select option in 'Generate & Rotate Service Report' 'View Latest Report Summary' 'Exit'; do
        case "$option" in
            'Generate & Rotate Service Report') generate_report ;;
            'View Latest Report Summary') view_latest_report ;;
            Exit) echo 'Goodbye!'; break ;;
            *) echo 'Invalid choice. Please try again.' ;;
        esac
        echo
    done
}

main_menu
