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
        log "Estado anterior encontrado. Abortando para evitar inconsistências."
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
        log "Nenhum target Docker ativo encontrado."
        return 0
    fi

    printf '%s\n' "${targets[@]}" > "$STATE_FILE"

    log "Targets encontrados: ${targets[*]}"
    log "Parando serviços Docker..."

    for target in "${targets[@]}"; do
        if ! systemctl stop "$target"; then
            log "Falha ao parar $target. Tentando recuperar os serviços."

            for restart_target in "${targets[@]}"; do
                systemctl start "$restart_target" || true
            done

            rm -f "$STATE_FILE"
            return 1
        fi
    done

    log "Todos os targets foram parados."
}

cleanup() {
    if [[ ! -f "$STATE_FILE" ]]; then
        log "Nenhum estado de parada encontrado."
        return 0
    fi

    mapfile -t targets < "$STATE_FILE"

    log "Iniciando novamente os serviços Docker..."

    local failed=0

    for target in "${targets[@]}"; do
        if ! systemctl start "$target"; then
            log "Falha ao iniciar $target."
            failed=1
        fi
    done

    if [[ "$failed" -eq 0 ]]; then
        rm -f "$STATE_FILE"
        log "Todos os targets foram iniciados."
    else
        log "Existem serviços que precisam de recuperação manual."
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
        echo "Uso: $0 {prepare|cleanup}"
        exit 1
        ;;
esac
