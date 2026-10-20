#!/usr/bin/env bash
# Watermark: Living_Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Copyright (c) 2026 Living Sin (intricos777-dot) + AI agents (Hermes, Lia, opencode) - collaborative work
# Licensed under Living Sin Proprietary License (LSPL-1.0)
# See LICENSE file for details.
#
# BCH FAUCET WATCHDOG — watches bch-faucet.service (port 3401)
# Usage: faucet_watchdog.sh [--once]
#
set -euo pipefail

SERVICE="bch-faucet.service"
PORT=3401
HEALTH_URL="http://localhost:${PORT}/api/status"
PROJECT_DIR="$HOME/Projects/bch-faucet"
ENV_FILE="${PROJECT_DIR}/.env"
LOG_DIR="$HOME/.local/share/watchdog"
LOG_FILE="${LOG_DIR}/faucet_watchdog.log"
[[ ! -d "$LOG_DIR" ]] && mkdir -p "$LOG_DIR" 2>/dev/null || true
CHECK_INTERVAL=30
ONCE=false

# ---- parse args ----
for arg in "$@"; do
  case "$arg" in
    --once) ONCE=true ;;
  esac
done

# ---- helpers ----
log() {
  local level="$1"; shift
  local msg="$*"
  local ts
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  echo "[${ts}] [${level}] ${msg}" | tee -a "$LOG_FILE"
  logger -t "watchdog-faucet" -p "daemon.${level}" "${msg}"
}

cleanup_node_zombies() {
  # Find stale node processes related to bch-faucet that are NOT supervised by systemd
  local killed=0
  while IFS= read -r pid; do
    if [[ -n "$pid" ]]; then
      local ppid
      ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
      if [[ "$ppid" == "1" ]]; then
        log "WARN" "Found orphaned node PID ${pid} (ppid=1), killing..."
        kill -9 "$pid" 2>/dev/null || true
        killed=$((killed + 1))
      fi
    fi
  done < <(pgrep -f "bch-faucet" | grep -v "$(cat /var/run/bch-faucet.pid 2>/dev/null || echo '')" || true)
  if [[ $killed -gt 0 ]]; then
    log "INFO" "Cleaned ${killed} orphaned node process(es)"
  fi
}

check_env() {
  if [[ ! -f "$ENV_FILE" ]]; then
    log "ERROR" ".env missing at ${ENV_FILE} — service cannot start securely"
    return 1
  fi
  # Check that critical keys are non-empty (never log values)
  local missing=0
  for key in "${!ENV_FILE[@]}"; do :; done  # placeholder — we only check file existence
  if [[ ! -s "$ENV_FILE" ]]; then
    log "ERROR" ".env exists but is empty"
    return 1
  fi
  log "INFO" ".env verified present (non-empty)"
  return 0
}

health_check() {
  if curl -sf --max-time 10 "$HEALTH_URL" > /dev/null 2>&1; then
    return 0
  else
    return 1
  fi
}

heal() {
  log "WARN" "Health check FAILED for ${SERVICE} — initiating self-heal"

  cleanup_node_zombies

  if ! check_env; then
    log "ERROR" "Cannot auto-heal: .env missing or empty. Manual intervention required."
    return 1
  fi

  log "INFO" "Restarting ${SERVICE}..."
  if systemctl --user restart "$SERVICE" 2>&1 | tee -a "$LOG_FILE"; then
    log "INFO" "Restart command issued for ${SERVICE}"
    # Wait and verify
    local waited=0
    while [[ $waited -lt 30 ]]; do
      sleep 2
      waited=$((waited + 2))
      if systemctl --user is-active --quiet "$SERVICE"; then
        log "INFO" "${SERVICE} is active after ${waited}s — heal OK"
        return 0
      fi
    done
    log "ERROR" "${SERVICE} did not become active within 30s of restart"
    return 1
  else
    log "ERROR" "Failed to issue restart for ${SERVICE}"
    return 1
  fi
}

run_once() {
  log "INFO" "=== SINGLE-RUN MODE ==="
  local svc_state
  svc_state=$(systemctl --user is-active "$SERVICE" 2>/dev/null || echo "inactive")
  log "INFO" "Service state: ${svc_state}"

  if [[ "$svc_state" == "active" ]]; then
    if health_check; then
      log "INFO" "Health check PASSED"
    else
      log "WARN" "Service active but health check failed — healing..."
      heal
    fi
  else
    log "WARN" "Service not active — healing..."
    heal
  fi

  cleanup_node_zombies
  log "INFO" "=== SINGLE-RUN COMPLETE ==="
}

run_loop() {
  log "INFO" "Watchdog started for ${SERVICE} (interval=${CHECK_INTERVAL}s)"
  trap 'log "INFO" "Received SIGTERM — exiting"; exit 0' SIGTERM SIGINT

  while true; do
    local svc_state
    svc_state=$(systemctl --user is-active "$SERVICE" 2>/dev/null || echo "inactive")

    if [[ "$svc_state" != "active" ]]; then
      log "WARN" "Service state: ${svc_state} — healing..."
      heal
    else
      if ! health_check; then
        log "WARN" "Health check failed despite active state — healing..."
        heal
      else
        log "DEBUG" "OK — service active and healthy"
      fi
    fi

    cleanup_node_zombies
    sleep "$CHECK_INTERVAL"
  done
}

# ---- main ----
mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
touch "$LOG_FILE" 2>/dev/null || true

if $ONCE; then
  run_once
else
  run_loop
fi
