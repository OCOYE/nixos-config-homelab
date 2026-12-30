#!/usr/bin/env bash

set -uo pipefail

STATE_DIR="/run/restic-container-backup"
STATE_FILE="$STATE_DIR/units"

log() {
    echo "[container-backup] $*"
}

prepare() {
    mkdir -p "$STATE_DIR"
    chmod 700 "$STATE_DIR"

    if [[ -e "$STATE_FILE" ]]; then
        log "Previous state found. Aborting to prevent inconsistencies."
        return 1
    fi

    # 1. Busca targets completos (seja gerado com prefixo docker-compose ou podman-compose)
    mapfile -t targets < <(
        systemctl list-units \
            --type=target \
            --state=active \
            --no-legend \
            'docker-compose-*-root.target' 'podman-compose-*-root.target' |
        awk '{print $1}'
    )

    # 2. Busca também serviços individuais do oci-containers (se houver algum fora de compose)
    mapfile -t services < <(
        systemctl list-units \
            --type=service \
            --state=active \
            --no-legend \
            'podman-*.service' |
        awk '{print $1}' |
        grep -vE '^podman-(auto-update|clean-transient|restart)\.service$' || true
    )

    # Junta tudo numa lista única
    local units=("${targets[@]}" "${services[@]}")

    if [[ ${#units[@]} -eq 0 ]]; then
        log "No active container targets or services found."
        return 0
    fi

    printf '%s\n' "${units[@]}" > "$STATE_FILE"

    log "Units found: ${units[*]}"
    log "Stopping container units..."

    for unit in "${units[@]}"; do
        # Verifica se a unit ainda está ativa (pois parar um target já para os serviços filhos dele)
        if systemctl is-active --quiet "$unit"; then
            if ! systemctl stop "$unit"; then
                log "Failed to stop $unit. Attempting to recover services."

                for restart_unit in "${units[@]}"; do
                    systemctl start "$restart_unit" || true
                done

                rm -f "$STATE_FILE"
                return 1
            fi
        fi
    done

    log "All container units have been stopped."
}

cleanup() {
    if [[ ! -f "$STATE_FILE" ]]; then
        log "No shutdown state found."
        return 0
    fi

    mapfile -t units < "$STATE_FILE"

    log "Restarting container units..."

    local failed=0

    for unit in "${units[@]}"; do
        if ! systemctl start "$unit"; then
            log "Failed to start $unit."
            failed=1
        fi
    done

    if [[ "$failed" -eq 0 ]]; then
        rm -f "$STATE_FILE"
        log "All container units have been started."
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
