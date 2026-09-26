#!/usr/bin/env bash
#
# BHM SELF-WATCHDOG — monitors the Business Health Monitor itself
# Usage: bhm_watchdog.sh [--once]
#
set -euo pipefail

SERVICE="business-health-monitor.service"
# Resolve from the script's own location: this used to be a hardcoded
# /home/sin/... path, which meant the watchdog watched a directory that does
# not exist on any other account.
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_DIR="${SELF_DIR}/config"
LOG_DIR="$HOME/.local/share/watchdog"
LOG_FILE="${LOG_DIR}/bhm_watchdog.log"
[[ ! -d "$LOG_DIR" ]] && mkdir -p "$LOG_DIR" 2>/dev/null || true
CHECK_INTERVAL=60
ONCE=false

for arg in "$@"; do
  case "$arg" in
    --once) ONCE=true ;;
  esac
done

log() {
  local level="$1"; shift
  local msg="$*"
  local ts
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  echo "[${ts}] [${level}] ${msg}" | tee -a "$LOG_FILE"
  logger -t "watchdog-bhm" -p "daemon.${level}" "${msg}"
}

check_dependencies() {
  local failed=0

  # Check that required tools are available
  for cmd in systemctl curl jq stat find grep; do
    if ! command -v "$cmd" &>/dev/null; then
      log "ERROR" "Required command '${cmd}' not found in PATH"
      failed=$((failed + 1))
    fi
  done

  # Check config directory
  if [[ ! -d "$CONFIG_DIR" ]]; then
    log "WARN" "Config directory ${CONFIG_DIR} does not exist"
    failed=$((failed + 1))
  else
    log "INFO" "Config directory ${CONFIG_DIR} exists"
  fi

  # Check self directory
  if [[ ! -d "$SELF_DIR" ]]; then
    log "ERROR" "BHM directory ${SELF_DIR} does not exist"
    failed=$((failed + 1))
  fi

  if [[ $failed -gt 0 ]]; then
    log "WARN" "${failed} dependency issue(s) found"
    return 1
  fi
  log "INFO" "All dependencies OK"
  return 0
}

check_config_files() {
  local config_files=(
    "${CONFIG_DIR}/services.yaml"
    "${CONFIG_DIR}/services.json"
  )
  local found_config=0
  for cf in "${config_files[@]}"; do
    if [[ -f "$cf" ]]; then
      log "INFO" "Config file ${cf} found"
      found_config=1
      if [[ ! -s "$cf" ]]; then
        log "WARN" "Config file ${cf} is empty"
      fi
    fi
  done
  if [[ $found_config -eq 0 ]]; then
    log "WARN" "No config files found in ${CONFIG_DIR} — BHM may not function"
    return 1
  fi
  return 0
}

heal() {
  log "WARN" "Self-health check FAILED — attempting self-heal"

  check_dependencies || true

  if ! check_config_files; then
    log "WARN" "Config files missing — verify BHM configuration"
  fi

  if systemctl --user is-active --quiet "$SERVICE"; then
    log "INFO" "Service is active — refreshing (reload)"
    systemctl --user reload "$SERVICE" 2>&1 | tee -a "$LOG_FILE" || true
    log "INFO" "Reload issued"
  else
    log "INFO" "Service not active — attempting restart"
    if systemctl --user restart "$SERVICE" 2>&1 | tee -a "$LOG_FILE"; then
      log "INFO" "Restart issued for ${SERVICE}"
      local waited=0
      while [[ $waited -lt 30 ]]; do
        sleep 2
        waited=$((waited + 2))
        if systemctl --user is-active --quiet "$SERVICE"; then
          log "INFO" "${SERVICE} active after ${waited}s — heal OK"
          return 0
        fi
      done
      log "ERROR" "${SERVICE} did not become active within 30s"
      return 1
    else
      log "ERROR" "Failed to restart ${SERVICE}"
      return 1
    fi
  fi
  return 0
}

run_once() {
  log "INFO" "=== SINGLE-RUN MODE (BHM SELF) ==="

  local svc_state
  svc_state=$(systemctl --user is-active "$SERVICE" 2>/dev/null || echo "inactive")
  log "INFO" "BHM service state: ${svc_state}"

  check_dependencies || true
  check_config_files || true

  if [[ "$svc_state" == "active" ]]; then
    log "INFO" "BHM is active — self-check passed"
  else
    log "WARN" "BHM not active — healing..."
    heal
  fi

  log "INFO" "=== SINGLE-RUN COMPLETE ==="
}

run_loop() {
  log "INFO" "BHM self-watchdog started (interval=${CHECK_INTERVAL}s)"
  trap 'log "INFO" "Received SIGTERM — exiting"; exit 0' SIGTERM SIGINT

  while true; do
    local svc_state
    svc_state=$(systemctl --user is-active "$SERVICE" 2>/dev/null || echo "inactive")

    if [[ "$svc_state" != "active" ]]; then
      log "WARN" "BHM service state: ${svc_state} — healing..."
      heal
    else
      check_dependencies || true
      check_config_files || true
      log "DEBUG" "BHM self-check OK"
    fi

    sleep "$CHECK_INTERVAL"
  done
}

mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
touch "$LOG_FILE" 2>/dev/null || true

if $ONCE; then
  run_once
else
  run_loop
fi
