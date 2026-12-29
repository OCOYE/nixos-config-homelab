#!/usr/bin/env bash

set -uo pipefail

STATE_DIR="/run/restic-docker-backup"
STATE_FILE="$STATE_DIR/targets"

log() {
    echo "[docker-backup] $*"
}

prepare() {
    mkdir -p "$STATE_DIR"
    chmod 700 "$STATE_DIR"

    if [[ -e "$STATE_FILE" ]]; then
        log "Previous state found. Aborting to prevent inconsistencies."
        return 1
    fi

    mapfile -t targets < <(
        systemctl list-units \
            --type=target \
            --state=active \
            --no-legend \
            'docker-compose-*-root.target' |
        awk '{print $1}'
    )

    if [[ ${#targets[@]} -eq 0 ]]; then
        log "No active Docker targets found."
        return 0
    fi

    printf '%s\n' "${targets[@]}" > "$STATE_FILE"

    log "Targets found: ${targets[*]}"
    log "Stopping Docker services..."

    for target in "${targets[@]}"; do
        if ! systemctl stop "$target"; then
            log "Failed to stop $target. Attempting to recover services."

            for restart_target in "${targets[@]}"; do
                systemctl start "$restart_target" || true
            done

            rm -f "$STATE_FILE"
            return 1
        fi
    done

    log "All targets have been stopped."
}

cleanup() {
    if [[ ! -f "$STATE_FILE" ]]; then
        log "No shutdown state found."
        return 0
    fi

    mapfile -t targets < "$STATE_FILE"

    log "Restarting Docker services..."

    local failed=0

    for target in "${targets[@]}"; do
        if ! systemctl start "$target"; then
            log "Failed to start $target."
            failed=1
        fi
    done

    if [[ "$failed" -eq 0 ]]; then
        rm -f "$STATE_FILE"
        log "All targets have been started."
    else
        log "Some services require manual recovery."
        return 1
    fi
}

case "${1:-}" in
    prepare)
        prepare
        ;;
    cleanup)
        cleanup
        ;;
    *)
        echo "Usage: $0 {prepare|cleanup}"
        exit 1
        ;;
esac
